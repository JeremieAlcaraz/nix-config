#import <Foundation/Foundation.h>
#import <ServiceManagement/ServiceManagement.h>

int main(int argc, const char **argv) { @autoreleasepool {
    if (argc != 3) return 2;
    NSString *action = @(argv[1]), *label = @(argv[2]);
    if ([label containsString:@"/"]) return 2;
    NSString *file = [label stringByAppendingString:@".plist"];
    if (![[NSFileManager defaultManager] fileExistsAtPath:
          [[[NSBundle mainBundle] bundlePath] stringByAppendingPathComponent:
           [@"Contents/Library/LaunchAgents" stringByAppendingPathComponent:file]]]) return 2;
    SMAppService *agent = [SMAppService agentServiceWithPlistName:file];
    NSError *error = nil;
    if ([action isEqualToString:@"register"]) {
        if (agent.status != SMAppServiceStatusEnabled && ![agent registerAndReturnError:&error]) {
            fprintf(stderr, "%s (%ld)\n", error.domain.UTF8String, (long)error.code);
            return 1;
        }
    } else if ([action isEqualToString:@"unregister"]) {
        if (agent.status != SMAppServiceStatusNotRegistered && ![agent unregisterAndReturnError:&error]) return 1;
        return 0;
    } else if (![action isEqualToString:@"status"]) return 2;
    printf("%ld\n", (long)agent.status);
    return agent.status == SMAppServiceStatusEnabled ? 0 : 1;
} }
