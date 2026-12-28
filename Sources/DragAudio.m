#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#include <stdbool.h>

@interface TockpinDragAudio : NSObject
@property(nonatomic,strong) AVAudioEngine *engine;
@property(nonatomic,strong) AVAudioPlayerNode *player;
@property(nonatomic,strong) AVAudioUnitVarispeed *speed;
@property(nonatomic,strong) AVAudioPCMBuffer *buffer;
@end
@implementation TockpinDragAudio
@end

void *TockpinCreateDragAudio(const char *localPath) {
    @try {
        NSURL *url = [NSURL fileURLWithFileSystemRepresentation:localPath isDirectory:NO relativeToURL:nil];
        AVAudioFile *file = [[AVAudioFile alloc] initForReading:url error:NULL];
        if (!file || file.length <= 1 || file.length >= 480000) return NULL;
        AVAudioPCMBuffer *buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:file.processingFormat frameCapacity:(AVAudioFrameCount)file.length];
        if (!buffer || ![file readIntoBuffer:buffer error:NULL]) return NULL;
        TockpinDragAudio *audio = [TockpinDragAudio new];
        audio.engine = [AVAudioEngine new];
        audio.player = [AVAudioPlayerNode new];
        audio.speed = [AVAudioUnitVarispeed new];
        audio.buffer = buffer;
        AVAudioUnitEQ *low = [[AVAudioUnitEQ alloc] initWithNumberOfBands:1];
        AVAudioUnitEQ *high = [[AVAudioUnitEQ alloc] initWithNumberOfBands:1];
        low.bands[0].filterType = AVAudioUnitEQFilterTypeLowPass;
        low.bands[0].frequency = 200.0;
        low.bands[0].bypass = NO;
        high.bands[0].filterType = AVAudioUnitEQFilterTypeHighPass;
        high.bands[0].frequency = 200.0;
        high.bands[0].bypass = NO;
        AVAudioMixerNode *mixer = audio.engine.mainMixerNode;
        mixer.outputVolume = 2.0;
        for (AVAudioNode *node in @[audio.player, audio.speed, low, high]) [audio.engine attachNode:node];
        AVAudioFormat *format = buffer.format;
        [audio.engine connect:audio.player to:audio.speed format:format];
        [audio.engine connect:audio.speed to:low format:format];
        [audio.engine connect:low to:high format:format];
        [audio.engine connect:high to:mixer format:format];
        [audio.engine prepare];
        return (__bridge_retained void *)audio;
    } @catch (__unused NSException *exception) {
        return NULL;
    }
}

bool TockpinWarmDragAudio(void *handle) {
    @try {
        TockpinDragAudio *audio = (__bridge TockpinDragAudio *)handle;
        return audio.engine.isRunning || [audio.engine startAndReturnError:NULL];
    } @catch (__unused NSException *exception) {
        return false;
    }
}

bool TockpinPlayDragAudio(void *handle, float rate) {
    @try {
        if (!TockpinWarmDragAudio(handle)) return false;
        TockpinDragAudio *audio = (__bridge TockpinDragAudio *)handle;
        [audio.player stop];
        audio.speed.rate = rate;
        [audio.player scheduleBuffer:audio.buffer atTime:nil options:0 completionHandler:nil];
        [audio.player play];
        return true;
    } @catch (__unused NSException *exception) {
        return false;
    }
}

void TockpinPauseDragAudio(void *handle) {
    @try {
        TockpinDragAudio *audio = (__bridge TockpinDragAudio *)handle;
        if (audio.engine.isRunning) {
            [audio.player stop];
            [audio.engine pause];
        }
    } @catch (__unused NSException *exception) {}
}

void TockpinReleaseDragAudio(void *handle) {
    TockpinDragAudio *audio = (__bridge_transfer TockpinDragAudio *)handle;
    @try { [audio.player stop]; [audio.engine stop]; }
    @catch (__unused NSException *exception) {}
}

#import <CoreGraphics/CoreGraphics.h>
@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(NSUInteger)w height:(NSUInteger)h refreshRate:(double)r;
@end
@interface CGVirtualDisplaySettings : NSObject
@property (strong) NSArray *modes; @property unsigned int hiDPI;
@end
@interface CGVirtualDisplayDescriptor : NSObject
@property (strong) dispatch_queue_t queue; @property (copy) NSString *name;
@property unsigned int maxPixelsWide, maxPixelsHigh, productID, vendorID, serialNum; @property CGSize sizeInMillimeters;
@end
@interface CGVirtualDisplay : NSObject
- (instancetype)initWithDescriptor:(id)d; - (BOOL)applySettings:(id)s; @property (readonly) unsigned int displayID;
@end
static id qaDisplay;
unsigned int TockpinQADisplay(bool on) {
    if (!on) { qaDisplay = nil; return 0; }
    CGVirtualDisplayDescriptor *d = [NSClassFromString(@"CGVirtualDisplayDescriptor") new];
    if (!d) return 0;
    d.queue = dispatch_get_global_queue(0, 0); d.name = @"QA"; d.maxPixelsWide = 1280; d.maxPixelsHigh = 720;
    d.productID = 0x1234; d.vendorID = 0x3456; d.serialNum = 7; d.sizeInMillimeters = CGSizeMake(600, 340);
    CGVirtualDisplay *v = [[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:d];
    CGVirtualDisplaySettings *t = [NSClassFromString(@"CGVirtualDisplaySettings") new];
    t.hiDPI = 0; t.modes = @[[[NSClassFromString(@"CGVirtualDisplayMode") alloc] initWithWidth:1280 height:720 refreshRate:60],
                             [[NSClassFromString(@"CGVirtualDisplayMode") alloc] initWithWidth:1024 height:576 refreshRate:60]];
    [v applySettings:t]; qaDisplay = v; return v.displayID;
}
