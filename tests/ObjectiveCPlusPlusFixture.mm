#import <Foundation/Foundation.h>
#import <vector>
#import <algorithm>

int main(void) {
    std::vector<int> values = {3, 1, 2};
    std::sort(values.begin(), values.end());
    NSLog(@"%@", [NSString stringWithFormat:@"%d,%d,%d", values[0], values[1], values[2]]);
    return values.size() == 3 ? 0 : 1;
}
