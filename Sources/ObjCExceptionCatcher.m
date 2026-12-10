#import "ObjCExceptionCatcher.h"

@implementation BerthExceptionCatcher

+ (BOOL)perform:(NS_NOESCAPE void (^)(void))block error:(NSError * _Nullable * _Nullable)error {
    @try {
        block();
        return YES;
    } @catch (NSException *exception) {
        if (error != NULL) {
            *error = [NSError errorWithDomain:@"Berth.ObjCException"
                                         code:1
                                     userInfo:@{
                                         NSLocalizedDescriptionKey: exception.reason ?: @"Unknown Objective-C exception",
                                         @"exception_name": exception.name,
                                     }];
        }
        return NO;
    }
}

@end
