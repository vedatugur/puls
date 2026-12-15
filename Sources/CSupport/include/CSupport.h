#import <Foundation/Foundation.h>

/// Runs a block and turns an Objective-C exception into an NSError.
/// AVAudioEngine reports bad formats and device failures by raising, which Swift cannot catch.
NSError * _Nullable SolenTry(void (NS_NOESCAPE ^ _Nonnull block)(void));
