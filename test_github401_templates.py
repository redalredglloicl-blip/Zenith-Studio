from pathlib import Path
import unittest

ROOT=Path(__file__).resolve().parent
def read(p): return (ROOT/p).read_text(encoding="utf-8")

class GitHub401TemplatesTest(unittest.TestCase):
 def test_github_reauth(self):
  ipa=read("App/IPAStudio.m");gh=read("App/GitHubRepositories.m");hdr=read("App/GitHubRepositories.h")
  for marker in ["validateIPAToken","isAuthError","Bad credentials","ZenithGitHubAuthInvalidNotification"]: self.assertIn(marker,gh+hdr)
  for marker in ["ensureGitHubSessionForAction","gitHubOnly","chooseGitHubRepositoryWithToken","performUploadGitHub","performDownloadGitHubWithToken","scope=repo","ربط GitHub"]: self.assertIn(marker,ipa)
  self.assertNotIn("تسجيل دخول GitHub واختيار",ipa)
 def test_error_limit_and_logs(self):
  for p in ["App/IPAStudio.m","App/main.m"]: self.assertIn('@"-ferror-limit", @"20"',read(p),p);self.assertNotIn("-ferror-limit=20",read(p),p)
  for p in ["App/IPAStudio.m","App/Studio.m"]:
   s=read(p);self.assertIn("120000",s,p);self.assertIn("ZenithStudio-BuildLog.txt",s,p);self.assertIn("تصدير السجل",s,p)
 def test_templates_multi_file(self):
  ipa=read("App/IPAStudio.m")
  for marker in ["IPATemplateFiles","Sources/AppDelegate","Sources/ViewController","Sources/Models/Greeting","README.md","Resources/README.txt","IPAProject.json","Sources/main.mm","<vector>","<string>","<algorithm>","greetingText","ZenithGreetingText","UIApplicationMain"]: self.assertIn(marker,ipa)
  # Swift: real SwiftUI @main + @StateObject counter template.
  swift=ROOT/"Resources/IPATemplates"/"Swift"
  self.assertIn("@main",(swift/"Sources/ZenithApp.swift").read_text(encoding="utf-8"))
  self.assertIn("@StateObject",(swift/"Sources/ContentView.swift").read_text(encoding="utf-8"))
  self.assertIn("ObservableObject",(swift/"Sources/Models/Counter.swift").read_text(encoding="utf-8"))
  self.assertTrue((swift/"Resources/README.txt").exists())
  # Dart is deleted entirely: no template, no UI entry.
  self.assertFalse((ROOT/"Resources/IPATemplates"/"Dart").exists())
  self.assertNotIn('"Dart"',ipa)
  js=ROOT/"Resources/IPATemplates"/"JavaScript"
  self.assertTrue((js/"Sources/main.js").exists());self.assertTrue((js/"Sources/Models/Greeting.js").exists())
  self.assertIn("greetingText",(js/"Sources/main.js").read_text(encoding="utf-8"))
 def test_language_detection(self):
  for p in ["App/IPAStudio.m","App/main.m"]:
   s=read(p)
   for marker in ["@interface","@implementation","IBOutlet","objective-c++"]: self.assertIn(marker,s,p)
 def test_file_browsers(self):
  for p in ["App/IPAStudio.m","App/Studio.m"]:
   s=read(p)
   for marker in ["currentFolder","createFile","createFolder","importFile","validEntryName","إنشاء ملف","إنشاء مجلد","استيراد"]: self.assertIn(marker,s,p)
 def test_tab_icons(self):
  s=read("App/Studio.m")
  self.assertIn("CGSizeMake(28,28)",s);self.assertIn("ZenithFillPolygon",s);self.assertIn("CGRectMake(2,2,24,24)",s)
 def test_ipa_archive_import_prompt(self):
  s=read("App/IPAStudio.m")
  for marker in ['#import "ArchiveImport.h"',"isArchiveFileName","هل تريد فك ضغط الملف؟",'@"نعم"','@"لا"',"TMCExtractArchive","TMCExtractDebPackage","removeImportedArchiveCopy","collectExtractedConflictsFrom","mergeExtractedFrom","processImportedURLs","TMCArchivePassword"]: self.assertIn(marker,s,marker)
  for suffix in ['@".zip"','@".7z"','@".rar"','@".tar"','@".gz"','@".bz2"','@".xz"']: self.assertIn(suffix,s,suffix)

 def test_scene_lifecycle_launch(self):
  ipa=read("App/IPAStudio.m")
  for marker in ["UIApplicationSceneManifest","UISceneDelegateClassName","UIWindowSceneSessionRoleApplication","UILaunchScreen","IPADetectSceneDelegateClass","IPAFallbackSceneDelegateSource","ZenithSceneSupport.m","Sources/SceneDelegate","configurationForConnectingSceneSession","initWithWindowScene"]: self.assertIn(marker,ipa,marker)
  self.assertNotIn("initWithFrame:UIScreen.mainScreen.bounds",ipa)
  for path,marker in [("Resources/IPATemplates/ZenithIPAHost.m","ZenithSceneDelegate")]:
   s=read(path);self.assertIn(marker,s);self.assertIn("UIWindowSceneDelegate",s);self.assertIn("initWithWindowScene",s);self.assertNotIn("initWithFrame:UIScreen.mainScreen.bounds",s)

 def test_generated_ipa_sdk_default(self):
  ipa=read("App/IPAStudio.m")
  self.assertIn('@"sdkVersion": @"16.4"',ipa)
  self.assertIn('sdkConfig[@"sdkVersion"] = @"16.4"',ipa)
  self.assertNotIn("تم ترحيل إعداد SDK القديم",ipa)

 def test_generated_ipa_launch_path(self):
  ipa=read("App/IPAStudio.m")
  start=ipa.index("static NSString *IPADetectSceneDelegateClass")
  end=ipa.index("static NSString *IPAFallbackSceneDelegateSource",start)
  detect=ipa[start:end]
  # Regression: template exclusion removes Sources/SceneDelegate.m from the
  # compiled sources but leaves its header in the project. Detection must not
  # walk the whole project and name that unimplemented class in the manifest.
  self.assertNotIn("enumeratorAtPath:projectPath",detect)
  for marker in ["implementedClasses","stringByDeletingPathExtension","importRegex","willConnectToSession"]:
   self.assertIn(marker,detect,marker)
  self.assertIn("if (!sceneDelegateClass.length)",ipa)
  self.assertIn('@"UISceneDelegateClassName": sceneDelegateClass',ipa)
  self.assertIn('@"-execute", @"-pie", @"-adhoc_codesign"',ipa)
  for marker in ["IPAValidateGeneratedExecutable","LC_MAIN","LC_CODE_SIGNATURE","PLATFORM_IOS","MH_EXECUTE","MH_PIE"]:
   self.assertIn(marker,ipa,marker)
  self.assertIn('@"CFBundleExecutable": executableName',ipa)
  self.assertIn('[executableName stringByAppendingPathExtension:@"app"]',ipa)
  self.assertIn('@"Payload" stringByAppendingPathComponent:rel',ipa)
  # Regression: the supplied ZenithApp.ipa contained only Info.plist and the
  # executable. Generated bundles must include the standard signer-facing
  # bundle seal files, a bundle-ID code-signature identifier, header room for
  # resigning, and modern chained fixups on supported deployment targets.
  for marker in ["IPAWriteCodeResources","_CodeSignature","CodeResources","PkgInfo","APPL????",'@"CFBundleSignature": @"????"',"linkedExecutablePath","[buildDir stringByAppendingPathComponent:bundleID]",'@"-headerpad", @"0x1000"','@"-fixup_chains"',"minimumMajor > 13"]:
   self.assertIn(marker,ipa,marker)
  # Regression: build 37's generated IPA still crashed instantly. Its
  # ad-hoc signature was a bare 704-byte SuperBlob (one CodeDirectory slot,
  # no entitlements/DER/CMS, zero padding), leaving the signer no room to
  # write the real signature. Studio must reserve signature space and the
  # validator must refuse a bare placeholder again.
  for marker in ["IPAReserveCodeSignatureSpace","desiredSignatureSize = 65536","signature.datasize >= 32768","CC_SHA256(bytes + start","updatedLinkedit.filesize += padding","if (!IPAReserveCodeSignatureSpace(executablePath"]:
   self.assertIn(marker,ipa,marker)
  # Regression: build 39 still crashed, while the identical ZenithTest
  # built with Apple ld opened. The only structural difference left was
  # legacy LC_DYLD_INFO_ONLY (LLD 14 ignores -fixup_chains) versus Apple
  # LC_DYLD_CHAINED_FIXUPS. Studio must convert legacy opcode streams to
  # chained fixups itself and refuse legacy output for iOS 14+.
  for marker in ["IPAConvertLegacyFixupsToChained","LC_DYLD_CHAINED_FIXUPS","LC_DYLD_EXPORTS_TRIE","DYLD_CHAINED_PTR_64_OFFSET","minimumMajor >= 14","hasChainedFixups","hasLegacyFixups","if (!IPAConvertLegacyFixupsToChained(executablePath"]:
   self.assertIn(marker,ipa,marker)

 def test_remote_patch_data_only(self):
  patch=read("App/RemotePatch.m");header=read("App/RemotePatch.h")
  for marker in ["spychat-4f8d5-default-rtdb.firebaseio.com/zenithStudio/patch.json",
                 "ZSRemotePatchValidate","previous.json","current.json",
                 "ZSRemotePatchSuppressedVersion","Checking for internal updates",
                 "Downloading internal updates","تم تطبيق التحديثات الداخلية %ld.",
                 "ZSRemotePatchCompilerFlag","ZSRemotePatchLinkerFlag",
                 "generatedPlist","ZenithIPAHost.m"]:
   self.assertIn(marker,patch,marker)
  self.assertIn("cannot replace Zenith Studio's native executable",header)
  self.assertIn('[ZSRemotePatch start]',read("App/main.m"))
  self.assertIn('[ZSRemotePatch translationForText:text english:YES]',read("App/StudioLanguage.m"))
  ipa=read("App/IPAStudio.m")
  for marker in ["templateFilesForType:type",'[ZSRemotePatch assetNamed:@"ZenithIPAHost.m"]',
                 '[ZSRemotePatch buildSettings][@"compilerFlags"]',
                 '[ZSRemotePatch buildSettings][@"linkerFlags"]',
                 '[ZSRemotePatch generatedPlistOverrides]']:
   self.assertIn(marker,ipa,marker)
  self.assertIn('"remotePatch"',read("App/Studio.m"))
  self.assertIn("App/RemotePatch.m",read("scripts/build.py"))

if __name__=="__main__": unittest.main()
