#import "AxsDialMateCallState.h"

@interface AxsDialMateCallState ()
@property (nonatomic, strong) NSMutableDictionary<NSUUID *, NSNumber *> *connectedCalls;
@property (nonatomic, strong) NSMutableOrderedSet<NSUUID *> *endedCalls;
@end

@implementation AxsDialMateCallState

- (instancetype)init {
    self = [super init];
    if (self) {
        _connectedCalls = [NSMutableDictionary dictionary];
        _endedCalls = [NSMutableOrderedSet orderedSet];
    }
    return self;
}

- (NSString *)axs_dialmate_updateCall:(NSUUID *)identifier outgoing:(BOOL)outgoing
                           connected:(BOOL)connected ended:(BOOL)ended initial:(BOOL)initial {
    if ([self.endedCalls containsObject:identifier]) return nil;
    NSNumber *previous = self.connectedCalls[identifier];
    if (ended) {
        [self.connectedCalls removeObjectForKey:identifier];
        [self.endedCalls addObject:identifier];
        if (self.endedCalls.count > 128) [self.endedCalls removeObjectAtIndex:0];
        if (initial || !previous) return nil;
        return outgoing ? @"isOldVibration" : @"inCallOldVibration";
    }
    // hasConnected 是单调状态，保持/恢复通话不会再次触发接通振动。
    self.connectedCalls[identifier] = @(previous.boolValue || connected);
    if (initial || previous.boolValue || !connected) return nil;
    return outgoing ? @"isCallVibration" : @"inCallVibration";
}

@end
