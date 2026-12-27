#import "BassPlayerPlugin.h"
#import <Network/Network.h>
#import "CYBassStream.h"
#import "bass_fx.h"

static NSString *versionString(DWORD version) {
    return [NSString stringWithFormat:@"%u.%u.%u.%u", version >> 24,
            (version >> 16) & 255, (version >> 8) & 255, version & 255];
}

static FlutterError *failure(NSString *operation, int code) {
    return [FlutterError errorWithCode:[NSString stringWithFormat:@"BASS_%d", code]
                               message:[NSString stringWithFormat:@"%@ 失败 (%d)", operation, code]
                               details:@{@"bassCode": @(code), @"operation": operation}];
}

@implementation BassPlayerPlugin {
    dispatch_queue_t _queue;
    dispatch_source_t _timer;
    nw_path_monitor_t _monitor;
    FlutterEventSink _sink;
    NSDictionary *_engineInfo;
    NSDictionary *_equalizer;
    NSObject *_loadToken;
    CYBassStream *_current;
    CYBassStream *_next;
    CYBassStream *_tail;
    NSString *_transition;
    NSNumber *_network;
    BOOL _mixEnabled;
    BOOL _reserved;
    BOOL _playing;
    BOOL _completed;
    BOOL _tracePlayback;
    BOOL _traceMix;
    float _volume;
    NSUInteger _source;
    NSUInteger _sequence;
}

+ (void)registerWithRegistrar:(NSObject<FlutterPluginRegistrar> *)registrar {
    BassPlayerPlugin *player = [BassPlayerPlugin new];
    player->_volume = 1;
    player->_queue = dispatch_queue_create("com.cyshine.music.bass", DISPATCH_QUEUE_SERIAL);
    FlutterMethodChannel *methods = [FlutterMethodChannel
        methodChannelWithName:@"com.cyshine.music/bass_player/methods"
              binaryMessenger:registrar.messenger];
    FlutterEventChannel *events = [FlutterEventChannel
        eventChannelWithName:@"com.cyshine.music/bass_player/events"
             binaryMessenger:registrar.messenger];
    [registrar addMethodCallDelegate:player channel:methods];
    [events setStreamHandler:player];
}

- (FlutterError *)onListenWithArguments:(id)arguments eventSink:(FlutterEventSink)sink {
    _sink = [sink copy];
    return nil;
}

- (FlutterError *)onCancelWithArguments:(id)arguments {
    _sink = nil;
    return nil;
}

- (void)emit:(NSDictionary *)event {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_sink) self->_sink(event);
    });
}

- (void)trace:(NSString *)action mix:(BOOL)mix {
    if (!(mix ? _traceMix : _tracePlayback)) return;
    [self emit:@{@"event": @"diagnostic", @"record": @{
        @"scope": mix ? @"groove-shift-trace" : @"player-trace",
        @"action": action, @"source": @(_source), @"positionMs": @(_current.positionMs),
    }}];
}

- (id)initializeEngine {
    if (_engineInfo) return _engineInfo;
    // audio_session owns AVAudioSession category, mixing and interruption policy.
    BASS_SetConfig(BASS_CONFIG_IOS_SESSION, BASS_IOS_SESSION_DISABLE);
    BASS_SetConfig(BASS_CONFIG_NET_TIMEOUT, 8000);
    BASS_SetConfig(BASS_CONFIG_NET_READTIMEOUT, 15000);
    BASS_SetConfig(BASS_CONFIG_NET_PREBUF, 10);
    BASS_SetConfig(BASS_CONFIG_NET_SEEK, 1);
    if (!BASS_Init(-1, 44100, 0, NULL, NULL) && BASS_ErrorGetCode() != BASS_ERROR_ALREADY) {
        return failure(@"initialize", BASS_ErrorGetCode());
    }
    NSMutableDictionary *plugins = [NSMutableDictionary dictionary];
    for (NSString *name in @[@"bassflac", @"bassape", @"bassopus", @"basswv", @"bassdsd"]) {
        NSString *path = [NSBundle.mainBundle.privateFrameworksPath
            stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.framework/%@", name, name]];
        HPLUGIN plugin = BASS_PluginLoad(path.fileSystemRepresentation, 0);
        const BASS_PLUGININFO *info = plugin ? BASS_PluginGetInfo(plugin) : NULL;
        plugins[name] = info ? versionString(info->version) :
            [NSString stringWithFormat:@"error %d", BASS_ErrorGetCode()];
    }
    _engineInfo = @{@"version": versionString(BASS_GetVersion()),
                    @"fxVersion": versionString(BASS_FX_GetVersion()), @"plugins": plugins};

    __weak BassPlayerPlugin *weakSelf = self;
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _queue);
    dispatch_source_set_timer(_timer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
    dispatch_source_set_event_handler(_timer, ^{ [weakSelf tick]; });
    dispatch_resume(_timer);

    _monitor = nw_path_monitor_create();
    nw_path_monitor_set_queue(_monitor, _queue);
    nw_path_monitor_set_update_handler(_monitor, ^(nw_path_t path) {
        BassPlayerPlugin *player = weakSelf;
        if (!player || !player->_monitor) return;
        // Boxing an Objective-C comparison directly sends an int to Flutter.
        NSNumber *available = [NSNumber numberWithBool:
            nw_path_get_status(path) != nw_path_status_unsatisfied];
        player->_network = available;
        [player emit:@{@"event": @"network", @"available": available}];
    });
    nw_path_monitor_start(_monitor);
    return _engineInfo;
}

- (void)setPlaying:(BOOL)playing {
    _playing = playing;
    if (!_timer) return;
    dispatch_source_set_timer(_timer, playing ? dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC)
                                              : DISPATCH_TIME_FOREVER,
                              100 * NSEC_PER_MSEC, 15 * NSEC_PER_MSEC);
}

- (NSMutableDictionary *)snapshot {
    NSString *state = @"ready";
    if (_loadToken) state = @"loading";
    else if (!_current) state = @"idle";
    else if (_completed) state = @"completed";
    else if (_playing && BASS_ChannelIsActive(_current.handle) == BASS_ACTIVE_STALLED) {
        state = @"buffering";
    }
    int64_t duration = _current ? _current.durationMs : -1;
    int64_t position = _completed && duration > 0 ? duration : _current.positionMs;
    NSMutableDictionary *map = [@{
        @"playing": [NSNumber numberWithBool:_playing], @"processingState": state,
        @"positionMs": @(position), @"bufferedPositionMs": @(_current.bufferedMs),
        @"durationMs": @(duration), @"snapshotSeq": @(++_sequence),
        @"sourceId": [NSString stringWithFormat:@"%@-%lu",
                      _current.remote ? @"remote" : @"local", (unsigned long)_source],
    } mutableCopy];
    if (_network) map[@"networkAvailable"] = _network;
    return map;
}

- (void)tick {
    if (!_playing || !_current) return;
    if (_tail && (BASS_ChannelIsActive(_tail.handle) == BASS_ACTIVE_STOPPED ||
                  !BASS_ChannelIsSliding(_tail.handle, BASS_ATTRIB_VOL))) {
        _tail = nil;
        [self phase:@"finished"];
        _transition = nil;
    }
    if (BASS_ChannelIsActive(_current.handle) == BASS_ACTIVE_STOPPED) {
        [self setPlaying:NO];
        int64_t remaining = _current.durationMs - _current.positionMs;
        if (_current.remote && remaining > 5000) {
            NSMutableDictionary *error = [self snapshot];
            error[@"event"] = @"error";
            error[@"processingState"] = @"error";
            error[@"operation"] = @"stream";
            error[@"errorCode"] = @(BASS_ERROR_TIMEOUT);
            error[@"errorMessage"] = @"网络音频流提前中断";
            [self emit:error];
            return;
        }
        _completed = YES;
    } else if (_next && !_reserved && _current.durationMs - _current.positionMs <= 4500) {
        _reserved = YES;
        [self phase:@"reserve"];
    }
    [self emit:[self snapshot]];
}

- (void)cancelLoad {
    if (_loadToken) BASS_StreamCancel((__bridge void *)_loadToken);
    _loadToken = nil;
}

- (void)stop {
    [self cancelLoad];
    [self cancelTransition];
    [self setPlaying:NO];
    _current = nil;
    _completed = NO;
}

// Opening a URL can block for seconds. Keep transport commands responsive and
// release a superseded channel without ever publishing it to Dart.
- (void)load:(NSDictionary *)arguments reply:(FlutterResult)reply {
    [self stop];
    ++_source;
    NSObject *token = [NSObject new];
    _loadToken = token;
    [self trace:@"load" mix:NO];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        CYBassStream *stream = [CYBassStream open:arguments token:token];
        int code = stream ? 0 : BASS_ErrorGetCode();
        dispatch_async(self->_queue, ^{
            if (self->_loadToken != token) {
                reply(@{});
                return;
            }
            self->_loadToken = nil;
            if (!stream) {
                reply(failure(@"load", code));
                return;
            }
            self->_current = stream;
            BASS_ChannelSetAttribute(stream.handle, BASS_ATTRIB_VOL, self->_volume);
            int eqError = [stream setEqualizer:self->_equalizer];
            if (eqError) [self trace:@"eq_attach_failed" mix:NO];
            reply([self snapshot]);
        });
    });
}

- (void)phase:(NSString *)phase {
    if (!_transition) return;
    NSMutableDictionary *map = [self snapshot];
    map[@"event"] = @"groove-shift";
    map[@"phase"] = phase;
    map[@"transitionId"] = _transition;
    [self emit:map];
    [self trace:phase mix:YES];
}

- (void)cancelTransition {
    if (_tail) BASS_ChannelSetAttribute(_current.handle, BASS_ATTRIB_VOL, _volume);
    _next = nil;
    _tail = nil;
    _reserved = NO;
    [self phase:@"cancelled"];
    _transition = nil;
}

- (void)prepareNext:(NSDictionary *)arguments {
    [self cancelTransition];
    if (!_mixEnabled || !_current || _current.remote ||
        ![arguments[@"id"] isKindOfClass:NSString.class] ||
        ![arguments[@"uri"] isKindOfClass:NSString.class] ||
        ![NSURL URLWithString:arguments[@"uri"]].isFileURL) return;
    NSString *identifier = arguments[@"id"];
    _transition = identifier;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        CYBassStream *stream = [CYBassStream open:arguments token:nil];
        dispatch_async(self->_queue, ^{
            if (![self->_transition isEqual:identifier]) return;
            if (stream.durationMs < 10000 || self->_current.durationMs < 10000) {
                [self cancelTransition];
                return;
            }
            [stream setEqualizer:self->_equalizer];
            self->_next = stream;
        });
    });
}

// Dart validates the play order before both local channels overlap. BASS runs
// the ramps on its playback clock, including when the screen is locked.
- (void)confirmNext:(NSString *)identifier {
    if (!_reserved || ![_transition isEqual:identifier]) return;
    int64_t remaining = _current.durationMs - _current.positionMs;
    if (!_playing || !_next || remaining < 250) {
        [self cancelTransition];
        return;
    }
    DWORD fade = (DWORD)MIN(remaining, 4500);
    BASS_ChannelSetAttribute(_next.handle, BASS_ATTRIB_VOL, 0);
    if (!BASS_ChannelPlay(_next.handle, NO)) {
        [self cancelTransition];
        return;
    }
    BASS_ChannelSlideAttribute(_current.handle, BASS_ATTRIB_VOL, 0, fade);
    BASS_ChannelSlideAttribute(_next.handle, BASS_ATTRIB_VOL, _volume, fade);
    _tail = _current;
    _current = _next;
    _next = nil;
    _reserved = NO;
    ++_source;
    [self phase:@"handoff"];
}

- (void)handleMethodCall:(FlutterMethodCall *)call result:(FlutterResult)result {
    FlutterResult reply = ^(id value) {
        dispatch_async(dispatch_get_main_queue(), ^{ result(value); });
    };
    dispatch_async(_queue, ^{ [self perform:call reply:reply]; });
}

- (void)perform:(FlutterMethodCall *)call reply:(FlutterResult)reply {
    NSString *method = call.method;
    NSDictionary *args = call.arguments;
    if ([method isEqualToString:@"initialize"]) {
        reply([self initializeEngine]);
        return;
    } else if ([method isEqualToString:@"load"]) {
        [self load:args reply:reply];
        return;
    } else if ([method isEqualToString:@"play"]) {
        if (!_current) { reply(failure(method, BASS_ERROR_HANDLE)); return; }
        BASS_Start();
        if (!BASS_ChannelPlay(_current.handle, _completed)) {
            reply(failure(method, BASS_ErrorGetCode()));
            return;
        }
        if (_tail) BASS_ChannelPlay(_tail.handle, NO);
        _completed = NO;
        [self setPlaying:YES];
    } else if ([method isEqualToString:@"pause"]) {
        if (_playing) {
            BASS_ChannelPause(_current.handle);
            if (_tail) BASS_ChannelPause(_tail.handle);
            [self setPlaying:NO];
        }
    } else if ([method isEqualToString:@"stop"]) {
        [self stop];
    } else if ([method isEqualToString:@"seek"]) {
        [self cancelTransition];
        if (_current && ![_current seek:[args[@"positionMs"] longLongValue]]) {
            reply(failure(method, BASS_ErrorGetCode()));
            return;
        }
        _completed = NO;
    } else if ([method isEqualToString:@"setVolume"]) {
        _volume = [args[@"volume"] floatValue];
        if (_current) BASS_ChannelSetAttribute(_current.handle, BASS_ATTRIB_VOL, _volume);
    } else if ([method isEqualToString:@"setEqualizer"]) {
        _equalizer = args;
        [_next setEqualizer:args];
        int code = [_current setEqualizer:args];
        if (code) { reply(failure(method, code)); return; }
    } else if ([method isEqualToString:@"setGrooveShift"]) {
        _mixEnabled = [args[@"enabled"] boolValue];
        if (!_mixEnabled) [self cancelTransition];
    } else if ([method isEqualToString:@"setGrooveShiftNext"]) {
        [self prepareNext:args];
    } else if ([method isEqualToString:@"confirmGrooveShift"]) {
        [self confirmNext:args[@"id"]];
    } else if ([method isEqualToString:@"cancelGrooveShift"]) {
        [self cancelTransition];
    } else if ([method isEqualToString:@"setDiagnosticRecording"]) {
        _tracePlayback = [args[@"playback"] boolValue];
        _traceMix = [args[@"smartTransition"] boolValue];
    } else if ([method isEqualToString:@"dispose"]) {
        [self dispose];
        reply(nil);
        return;
    } else {
        reply(FlutterMethodNotImplemented);
        return;
    }
    [self trace:method mix:NO];
    reply([self snapshot]);
}

- (void)dispose {
    [self stop];
    if (_timer) dispatch_source_cancel(_timer);
    if (_monitor) nw_path_monitor_cancel(_monitor);
    _monitor = nil;
    _timer = nil;
    if (_engineInfo) {
        BASS_PluginFree(0);
        BASS_Free();
        _engineInfo = nil;
    }
}

- (void)detachFromEngineForRegistrar:(NSObject<FlutterPluginRegistrar> *)registrar {
    _sink = nil;
    dispatch_async(_queue, ^{ [self dispose]; });
}

@end
