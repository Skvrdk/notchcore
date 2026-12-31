// Since macOS 15.4 only Apple-signed processes may read Now Playing, so the app runs
// /usr/bin/perl, which loads this library. stdout: one JSON object per change.
// stdin: one MediaRemote command number per line, or "s<seconds>" to seek; EOF (the app is gone) ends the process.
#import <Foundation/Foundation.h>
#import <dlfcn.h>

static void (*getInfo)(dispatch_queue_t, void (^)(NSDictionary *));
static void (*getApp)(dispatch_queue_t, void (^)(NSString *));
static NSData *lastArt;

static void emit(NSDictionary *info, NSString *app) {
    id (^get)(NSString *) = ^(NSString *key) {
        return info[[@"kMRMediaRemoteNowPlayingInfo" stringByAppendingString:key]];
    };
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    out[@"title"] = get(@"Title") ?: @"";
    out[@"artist"] = get(@"Artist") ?: @"";
    out[@"duration"] = get(@"Duration") ?: @0;
    out[@"elapsed"] = get(@"ElapsedTime") ?: @0;
    out[@"rate"] = get(@"PlaybackRate") ?: @0;
    out[@"timestamp"] = @([(get(@"Timestamp") ?: NSDate.date) timeIntervalSince1970]);
    out[@"app"] = app ?: @"";
    out[@"podcast"] = @([[get(@"MediaType") description] containsString:@"Podcast"]);
    out[@"shuffle"] = get(@"ShuffleMode") ?: @0; // 0: the player does not say, 1: off
    out[@"repeats"] = get(@"RepeatMode") ?: @0;
    // Artwork is large: send it only when it changes, "" when it goes away.
    NSData *art = get(@"ArtworkData");
    if (art != lastArt && ![art isEqual:lastArt]) {
        out[@"art"] = art ? [art base64EncodedStringWithOptions:0] : @"";
        lastArt = art;
    }
    // A live stream reports an infinite duration, which JSON cannot hold.
    if (!isfinite([out[@"duration"] doubleValue])) out[@"duration"] = @0;
    NSData *json = [NSJSONSerialization isValidJSONObject:out]
        ? [NSJSONSerialization dataWithJSONObject:out options:0 error:nil] : nil;
    if (!json) return;
    fwrite(json.bytes, 1, json.length, stdout);
    fputc('\n', stdout);
    fflush(stdout);
}

void notchcore_main(void) {
    void *mr = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    getInfo = mr ? dlsym(mr, "MRMediaRemoteGetNowPlayingInfo") : NULL;
    getApp = mr ? dlsym(mr, "MRMediaRemoteGetNowPlayingApplicationDisplayID") : NULL;
    void (*subscribe)(dispatch_queue_t) = mr ? dlsym(mr, "MRMediaRemoteRegisterForNowPlayingNotifications") : NULL;
    Boolean (*send)(int, id) = mr ? dlsym(mr, "MRMediaRemoteSendCommand") : NULL;
    void (*seek)(double) = mr ? dlsym(mr, "MRMediaRemoteSetElapsedTime") : NULL;
    if (!getInfo || !getApp || !subscribe || !send || !seek) { fputs("MediaRemote API is missing\n", stderr); exit(1); }

    void (^refresh)(id) = ^(id note) {
        getApp(dispatch_get_main_queue(), ^(NSString *app) {
            getInfo(dispatch_get_main_queue(), ^(NSDictionary *info) { emit(info, app); });
        });
    };
    subscribe(dispatch_get_main_queue());
    for (NSString *name in @[@"InfoDidChange", @"ApplicationDidChange", @"ApplicationIsPlayingDidChange"])
        [NSNotificationCenter.defaultCenter
            addObserverForName:[NSString stringWithFormat:@"kMRMediaRemoteNowPlaying%@Notification", name]
            object:nil queue:NSOperationQueue.mainQueue usingBlock:refresh];
    refresh(nil);

    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        char line[32];
        while (fgets(line, sizeof line, stdin)) {
            BOOL seeking = line[0] == 's';
            double value = atof(line + seeking);
            dispatch_async(dispatch_get_main_queue(), ^{ if (seeking) seek(value); else send((int)value, nil); });
        }
        exit(0);
    });
    [NSRunLoop.mainRunLoop run];
}
