#import "CSupport.h"

NSError * _Nullable SolenTry(void (NS_NOESCAPE ^ _Nonnull block)(void)) {
    @try {
        block();
        return nil;
    } @catch (NSException *e) {
        NSString *reason = e.reason ?: e.name;
        return [NSError errorWithDomain:@"Solen.ObjC" code:1 userInfo:@{NSLocalizedDescriptionKey: reason}];
    }
}
