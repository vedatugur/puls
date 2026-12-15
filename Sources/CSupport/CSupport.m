#import "CSupport.h"

NSError * _Nullable PulsTry(void (NS_NOESCAPE ^ _Nonnull block)(void)) {
    @try {
        block();
        return nil;
    } @catch (NSException *e) {
        NSString *reason = e.reason ?: e.name;
        return [NSError errorWithDomain:@"Puls.ObjC" code:1 userInfo:@{NSLocalizedDescriptionKey: reason}];
    }
}
