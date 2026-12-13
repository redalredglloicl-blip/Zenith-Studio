#!/usr/bin/env bash
# Filebin is unreachable for the user; fail those calls so the script falls through to the next hosts.
curl() {
  case "$*" in *filebin*) return 1;; esac
  command curl "$@"
}

# Upload Zenith-Studio.ipa to a direct-download host and verify the result.
#
# Order: name-preserving hosts first (Filebin, bashupload.app, temp.sh,
# tmpfiles.org), then direct hosts whose file name may differ (uguu.se,
# 0x0.st, qurl.sh, Litterbox), and Catbox only as the last resort.
#
# A host only counts as delivered when a HEAD or 1-byte range request proves
# the remote size equals the local size and, for name-preserving hosts, the
# download name is Zenith-Studio.ipa (URL path or Content-Disposition).
# HTML landing pages never count. Exits non-zero if every host fails; the
# caller is responsible for retaining the IPA artifact before running this.
set -u

IPA="${1:-Zenith-Studio.ipa}"
NAME="Zenith-Studio.ipa"

if [ ! -f "$IPA" ]; then
  echo "upload_ipa: $IPA not found" >&2
  exit 1
fi

SIZE="$(stat -f%z "$IPA" 2>/dev/null || stat -c%s "$IPA")"
SHA="$(shasum -a 256 "$IPA" 2>/dev/null | awk '{print $1}')"
[ -n "$SHA" ] || SHA="$(sha256sum "$IPA" | awk '{print $1}')"
echo "IPA size: $SIZE bytes"
echo "IPA sha256: $SHA"

summary() {
  if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    printf '%s\n' "$1" >> "$GITHUB_STEP_SUMMARY"
  fi
}

# Parse the final header block of a curl -D dump. Prints:
# status<TAB>content-length<TAB>content-range-total<TAB>content-type<TAB>disposition
parse_headers() {
  python3 - "$1" <<'PYEOF'
import sys
try:
    raw = open(sys.argv[1], 'rb').read().decode('iso-8859-1')
except Exception:
    raw = ''
blocks = [b for b in raw.replace('\r\n', '\n').split('\n\n') if b.strip()]
status = length = total = ctype = disposition = ''
if blocks:
    lines = blocks[-1].split('\n')
    parts = lines[0].split()
    if len(parts) >= 2:
        status = parts[1]
    for line in lines[1:]:
        if ':' not in line:
            continue
        key, value = line.split(':', 1)
        key, value = key.strip().lower(), value.strip()
        if key == 'content-length':
            length = value
        elif key == 'content-range' and '/' in value:
            total = value.rsplit('/', 1)[1].strip()
        elif key == 'content-type':
            ctype = value
        elif key == 'content-disposition':
            disposition = value
print('\t'.join([status, length, total, ctype, disposition]))
PYEOF
}

name_ok() {
  # $1 = url, $2 = content-disposition
  case "${1%%\?*}" in
    */"$NAME") return 0 ;;
  esac
  case "$2" in
    *"$NAME"*) return 0 ;;
  esac
  return 1
}

# verify_url <url> <GET|POST> <require-name 1|0>
verify_url() {
  url="$1"; method="$2"; require_name="$3"
  [ -n "$url" ] || return 1
  hdr="$(mktemp)"

  if [ "$method" = "GET" ]; then
    curl -sSIL --connect-timeout 30 --max-time 120 -D "$hdr" -o /dev/null "$url" 2>/dev/null
    fields="$(parse_headers "$hdr")"
    status="$(printf '%s' "$fields" | cut -f1)"
    length="$(printf '%s' "$fields" | cut -f2)"
    ctype="$(printf '%s' "$fields" | cut -f4)"
    disposition="$(printf '%s' "$fields" | cut -f5)"
    echo "verify $url HEAD status=$status content-length=$length type=$ctype disposition=$disposition"
    if [ "$length" = "$SIZE" ]; then
      case "$ctype" in
        text/html*) echo "verify $url HEAD is an HTML page; checking range request" ;;
        *)
          if [ "$require_name" = "0" ] || name_ok "$url" "$disposition"; then
            rm -f "$hdr"; return 0
          fi
          echo "verify $url HEAD size ok but name unproven; checking range request"
          ;;
      esac
    fi
  fi

  # 1-byte range request; body is discarded after the first byte so a host
  # that ignores Range does not make us download the whole IPA again.
  if [ "$method" = "POST" ]; then
    curl -sSL --connect-timeout 30 --max-time 120 -X POST -r 0-0 -D "$hdr" "$url" 2>/dev/null | head -c 1 >/dev/null
  else
    curl -sSL --connect-timeout 30 --max-time 120 -r 0-0 -D "$hdr" "$url" 2>/dev/null | head -c 1 >/dev/null
  fi
  fields="$(parse_headers "$hdr")"
  status="$(printf '%s' "$fields" | cut -f1)"
  length="$(printf '%s' "$fields" | cut -f2)"
  total="$(printf '%s' "$fields" | cut -f3)"
  ctype="$(printf '%s' "$fields" | cut -f4)"
  disposition="$(printf '%s' "$fields" | cut -f5)"
  rm -f "$hdr"
  echo "verify $url $method range status=$status content-length=$length content-range-total=$total type=$ctype disposition=$disposition expected=$SIZE"
  case "$ctype" in text/html*) return 1 ;; esac
  case "$status" in 200|206) ;; *) return 1 ;; esac
  if [ "$total" != "$SIZE" ] && [ "$length" != "$SIZE" ]; then
    return 1
  fi
  if [ "$require_name" = "1" ] && ! name_ok "$url" "$disposition"; then
    echo "verify $url size ok but download name is not $NAME"
    return 1
  fi
  return 0
}

delivered() {
  echo "DOWNLOAD: $1"
  echo "SIZE: $SIZE bytes"
  echo "SHA256: $SHA"
  summary "### Zenith-Studio.ipa download"
  summary ""
  summary "- Direct link: $1"
  summary "- Size: $SIZE bytes"
  summary "- SHA-256: \`$SHA\`"
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    echo "download_url=$1" >> "$GITHUB_OUTPUT"
  fi
  exit 0
}

# upload <curl args...> ; prints response body, logs HTTP status to stderr
upload() {
  curl -sS --connect-timeout 30 --max-time 900 \
    --retry 2 --retry-delay 5 --retry-connrefused \
    -w '\n__HTTP_STATUS__:%{http_code}' "$@" 2>&1
}

extract_url() {
  # $1 = text, $2 = host regex
  printf '%s' "$1" | grep -Eo "https://$2[^[:space:]\"'<>]+" | head -n 1
}

# --- 1. Filebin (name preserved, ~6 days) -----------------------------------
for TRY in 1 2; do
  BIN="zenith-studio-$(date +%s)-$RANDOM-$TRY"
  URL="https://filebin.net/$BIN/$NAME"
  echo "Trying Filebin: $URL"
  RESP="$(upload -X POST -H "Content-Type: application/octet-stream" --data-binary @"$IPA" "$URL" || true)"
  echo "filebin response: $RESP"
  verify_url "$URL" GET 1 && delivered "$URL"
done

# --- 2. bashupload.app (24h multi-download, name preserved) -----------------
echo "Trying bashupload.app"
RESP="$(upload -T "$IPA" -H "X-Expiration-Seconds: 86400" "https://bashupload.app/" || true)"
echo "bashupload response: $RESP"
URL="$(extract_url "$RESP" 'bashupload\.app/')"
[ -n "$URL" ] && verify_url "$URL" GET 1 && delivered "$URL"

# --- 3. temp.sh (3 days, name in URL; download is a form POST) --------------
echo "Trying temp.sh"
RESP="$(upload -F "file=@$IPA" "https://temp.sh/upload" || true)"
echo "temp.sh response: $RESP"
URL="$(extract_url "$RESP" 'temp\.sh/')"
if [ -n "$URL" ]; then
  case "$URL" in */"$NAME") ;; *) URL="$URL/$NAME" ;; esac
  verify_url "$URL" POST 1 && delivered "$URL"
fi

# --- 4. tmpfiles.org (<=100 MB, signed direct link, name preserved) ---------
if [ "$SIZE" -le 100000000 ]; then
  for EXPIRE in 172800 ""; do
    echo "Trying tmpfiles.org (expire=${EXPIRE:-default})"
    if [ -n "$EXPIRE" ]; then
      RESP="$(upload -F "file=@$IPA" -F "expire=$EXPIRE" "https://tmpfiles.org/api/v1/upload" || true)"
    else
      RESP="$(upload -F "file=@$IPA" "https://tmpfiles.org/api/v1/upload" || true)"
    fi
    echo "tmpfiles response: $RESP"
    VIEW_URL="$(printf '%s' "$RESP" | sed -n 's/.*"url"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1 | sed 's#\\/#/#g')"
    [ -n "$VIEW_URL" ] || continue
    # The returned URL is a viewer page; the raw file is a signed /dl/ link
    # embedded in that page. The unsigned /dl/ rewrite is tried as a fallback.
    PAGE="$(curl -sSL --connect-timeout 30 --max-time 120 "$VIEW_URL" 2>/dev/null || true)"
    SIGNED="$(printf '%s' "$PAGE" | grep -Eo "https://tmpfiles\.org/dl/[^\"'<> ]+/$NAME" | head -n 1)"
    [ -n "$SIGNED" ] && verify_url "$SIGNED" GET 1 && delivered "$SIGNED"
    DL_URL="$(printf '%s' "$VIEW_URL" | sed 's#tmpfiles.org/#tmpfiles.org/dl/#')"
    verify_url "$DL_URL" GET 1 && delivered "$DL_URL"
    # Upload itself worked but no direct link verified; a second upload with
    # a different expiry will not change that, so stop here.
    break
  done
else
  echo "tmpfiles skipped: IPA exceeds 100 MB"
fi

# --- Direct hosts below may rename the file; size is still verified. --------
echo "::warning::Name-preserving hosts failed; trying direct hosts that may rename the file"

# --- 5. uguu.se (<=128 MiB, ~3 hours) ---------------------------------------
if [ "$SIZE" -le 134217728 ]; then
  echo "Trying uguu.se"
  RESP="$(upload -F "files[]=@$IPA" "https://uguu.se/upload.php" || true)"
  echo "uguu response: $RESP"
  URL="$(printf '%s' "$RESP" | grep -Eo 'https://[^"]+\.ipa' | head -n 1 | sed 's#\\/#/#g')"
  [ -n "$URL" ] && verify_url "$URL" GET 0 && delivered "$URL"
fi

# --- 6. 0x0.st (<=512 MiB) ---------------------------------------------------
if [ "$SIZE" -le 536870912 ]; then
  echo "Trying 0x0.st"
  RESP="$(upload -A "Mozilla/5.0" -F "file=@$IPA" "https://0x0.st" || true)"
  echo "0x0 response: $RESP"
  URL="$(extract_url "$RESP" '0x0\.st/')"
  [ -n "$URL" ] && verify_url "$URL" GET 0 && delivered "$URL"
fi

# --- 7. qurl.sh --------------------------------------------------------------
if [ "$SIZE" -le 1073741824 ]; then
  echo "Trying qurl.sh"
  RESP="$(upload -T "$IPA" -H "X-Filename: $NAME" "https://qurl.sh/upload" || true)"
  echo "qurl response: $RESP"
  URL="$(extract_url "$RESP" 'qurl\.sh/')"
  if [ -n "$URL" ]; then
    verify_url "$URL" GET 1 && delivered "$URL"
    URL2="$(printf '%s' "$URL" | sed "s#/upload\$#/$NAME#")"
    [ "$URL2" != "$URL" ] && verify_url "$URL2" GET 1 && delivered "$URL2"
  fi
fi

# --- 8. Litterbox (72h) ------------------------------------------------------
if [ "$SIZE" -le 1073741824 ]; then
  echo "Trying Litterbox (72h)"
  RESP="$(upload -F "reqtype=fileupload" -F "time=72h" -F "fileToUpload=@$IPA" \
    "https://litterbox.catbox.moe/resources/internals/api.php" || true)"
  echo "litterbox response: $RESP"
  URL="$(extract_url "$RESP" 'litter\.catbox\.moe/')"
  [ -n "$URL" ] && verify_url "$URL" GET 0 && delivered "$URL"
fi

# --- 9. Catbox (last resort only) --------------------------------------------
if [ "$SIZE" -le 209715200 ]; then
  for TRY in 1 2; do
    echo "Trying Catbox (last resort) attempt $TRY"
    RESP="$(upload -F "reqtype=fileupload" -F "fileToUpload=@$IPA" \
      "https://catbox.moe/user/api.php" || true)"
    echo "catbox response: $RESP"
    URL="$(extract_url "$RESP" 'files\.catbox\.moe/')"
    [ -n "$URL" ] && verify_url "$URL" GET 0 && delivered "$URL"
  done
fi

echo "::error::All upload hosts failed; no verified direct download link"
summary "### Zenith-Studio.ipa download"
summary ""
summary "All external upload hosts failed. The IPA is retained as the **Zenith-Studio-ipa** workflow artifact ($SIZE bytes, SHA-256 \`$SHA\`)."
exit 1
