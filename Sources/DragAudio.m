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
