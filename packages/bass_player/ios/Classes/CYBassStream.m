#import "CYBassStream.h"
#import "bass_fx.h"
#import <math.h>

@implementation CYBassStream {
    HFX _effects[34]; // input gain, up to 32 biquads, output gain
    int _effectCount;
}

+ (instancetype)open:(NSDictionary *)arguments token:(NSObject *)token {
    NSString *uri = arguments[@"uri"];
    if (![uri isKindOfClass:NSString.class]) return nil;
    NSURL *url = [NSURL URLWithString:uri];
    HSTREAM handle = 0;
    if (url.isFileURL) {
        handle = BASS_StreamCreateFile(BASS_FILE_NAME, url.fileSystemRepresentation,
                                       0, 0, BASS_SAMPLE_FLOAT | BASS_STREAM_PRESCAN);
    } else if ([@[@"http", @"https", @"ftp"] containsObject:url.scheme.lowercaseString]) {
        NSMutableString *request = [uri mutableCopy];
        NSDictionary *headers = arguments[@"headers"];
        NSCharacterSet *newline = NSCharacterSet.newlineCharacterSet;
        for (NSString *key in headers) {
            NSString *value = headers[key];
            if ([key rangeOfCharacterFromSet:newline].location != NSNotFound ||
                [value rangeOfCharacterFromSet:newline].location != NSNotFound ||
                [key containsString:@":"]) continue;
            [request appendFormat:@"\r\n%@: %@", key, value];
        }
        if (request.length != uri.length) [request appendString:@"\r\n"];
        // A non-block stream retains downloaded data for backward seeking.
        BASS_SetConfig(BASS_CONFIG_NET_BUFFER | BASS_CONFIG_THREAD,
                       [arguments[@"shortNetworkPrebuffer"] boolValue] ? 5000 : 20000);
        handle = BASS_StreamCreateURL(request.UTF8String, 0, BASS_SAMPLE_FLOAT,
                                      NULL, (__bridge void *)token);
    }
    if (!handle) return nil;
    CYBassStream *stream = [CYBassStream new];
    stream->_handle = handle;
    stream->_remote = !url.isFileURL;
    return stream;
}

- (void)dealloc {
    if (_handle) BASS_StreamFree(_handle);
}

- (int64_t)milliseconds:(QWORD)bytes {
    if (bytes == (QWORD)-1) return -1;
    double seconds = BASS_ChannelBytes2Seconds(_handle, bytes);
    return seconds < 0 ? -1 : llround(seconds * 1000);
}

- (int64_t)positionMs {
    return MAX(0, [self milliseconds:BASS_ChannelGetPosition(_handle, BASS_POS_BYTE)]);
}

- (int64_t)durationMs {
    return [self milliseconds:BASS_ChannelGetLength(_handle, BASS_POS_BYTE)];
}

- (int64_t)bufferedMs {
    int64_t duration = self.durationMs;
    if (!_remote) return MAX(0, duration);
    QWORD downloaded = BASS_StreamGetFilePosition(_handle, BASS_FILEPOS_DOWNLOAD);
    QWORD end = BASS_StreamGetFilePosition(_handle, BASS_FILEPOS_END);
    if (duration <= 0 || !end || end == (QWORD)-1 || downloaded == (QWORD)-1) {
        return self.positionMs;
    }
    return MAX(self.positionMs, llround(duration * MIN(1., (double)downloaded / end)));
}

- (BOOL)seek:(int64_t)milliseconds {
    int64_t duration = self.durationMs;
    if (duration > 0) milliseconds = MIN(duration - 1, milliseconds);
    QWORD bytes = BASS_ChannelSeconds2Bytes(_handle, MAX(0, milliseconds) / 1000.);
    return bytes != (QWORD)-1 && BASS_ChannelSetPosition(_handle, bytes, BASS_POS_BYTE);
}

- (BOOL)attach:(DWORD)type priority:(int)priority parameters:(const void *)parameters {
    HFX effect = BASS_ChannelSetFX(_handle, type, priority);
    if (!effect) return NO;
    _effects[_effectCount++] = effect;
    return BASS_FXSetParameters(effect, parameters) != 0;
}

- (BOOL)gain:(double)decibels priority:(int)priority {
    if (!decibels) return YES;
    BASS_BFX_VOLUME volume = {0, powf(10, decibels / 20.)};
    return [self attach:BASS_FX_BFX_VOLUME priority:priority parameters:&volume];
}

- (void)clearEffects {
    while (_effectCount > 0) BASS_ChannelRemoveFX(_handle, _effects[--_effectCount]);
}

- (int)setEqualizer:(NSDictionary *)config {
    [self clearEffects];
    if (![config[@"enabled"] boolValue]) return 0;
    BASS_CHANNELINFO info = {0};
    if (!BASS_ChannelGetInfo(_handle, &info)) return BASS_ErrorGetCode();
    BOOL ok = [self gain:[config[@"inputGainDb"] doubleValue] priority:100];
    for (NSDictionary *band in config[@"bands"]) {
        if (!ok || _effectCount >= 33) break;
        if (![band[@"enabled"] boolValue]) continue;
        NSString *filter = band[@"filter"];
        double q = fmax(0.1, fmin(10, [band[@"q"] doubleValue]));
        double gain = [band[@"gainDb"] doubleValue];
        BASS_BFX_BQF fx = {0};
        fx.lChannel = BASS_BFX_CHANALL;
        fx.fCenter = fmax(20, fmin(info.freq / 2. - 1, [band[@"frequencyHz"] doubleValue]));
        // Keep the same Q-to-bandwidth and Q-to-slope mappings as Android.
        if ([filter isEqualToString:@"peaking"]) {
            fx.lFilter = BASS_BFX_BQF_PEAKINGEQ;
            fx.fGain = gain;
            fx.fBandwidth = 2 * log2((sqrt(4 * q * q + 1) + 1) / (2 * q));
        } else if ([filter hasSuffix:@"Shelf"]) {
            fx.lFilter = [filter isEqualToString:@"lowShelf"] ?
                BASS_BFX_BQF_LOWSHELF : BASS_BFX_BQF_HIGHSHELF;
            double a = pow(10, gain / 40.);
            fx.fGain = gain;
            fx.fS = fmax(0.1, 1 / ((1 / (q * q) - 2) / (1 / a + a) + 1));
        } else {
            fx.lFilter = [filter isEqualToString:@"lowPass"] ?
                BASS_BFX_BQF_LOWPASS : BASS_BFX_BQF_HIGHPASS;
            fx.fQ = q;
        }
        ok = [self attach:BASS_FX_BFX_BQF priority:50 parameters:&fx];
    }
    if (ok) ok = [self gain:[config[@"outputGainDb"] doubleValue] priority:-100];
    if (ok) return 0;
    int error = BASS_ErrorGetCode();
    [self clearEffects];
    return error;
}

@end
