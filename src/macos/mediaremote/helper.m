// Now Playing bridge for Quickshell.
//
// MediaRemote only answers platform binaries since macOS 15.4, so Quickshell runs this
// library inside /usr/bin/perl (loaded through DynaLoader, see media.mm). It streams the
// system Now Playing state to stdout as JSON lines and executes commands read from stdin.
// It exits when stdin closes, i.e. when Quickshell goes away.
//
// Output lines:
//   {"type":"state", "playing":bool, "pid":int, "bundleId":str, "title":str, "artist":str,
//    "album":str, "duration":num, "elapsed":num, "rate":num, "timestamp":num, "artworkId":str}
//   {"type":"artwork", "id":str, "data":base64}
// Input lines: play | pause | toggle | stop | next | previous | seek <seconds>

#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <stdio.h>

typedef void (*MRGetInfo)(dispatch_queue_t, void (^)(NSDictionary*));
typedef void (*MRGetPlaying)(dispatch_queue_t, void (^)(Boolean));
typedef void (*MRGetPid)(dispatch_queue_t, void (^)(int));
typedef void (*MRGetClient)(dispatch_queue_t, void (^)(id));
typedef CFStringRef (*MRClientBundle)(id);
typedef void (*MRRegister)(dispatch_queue_t);
typedef Boolean (*MRSendCommand)(int, NSDictionary*);
typedef void (*MRSetElapsed)(double);

static MRGetInfo getInfo;
static MRGetPlaying getPlaying;
static MRGetPid getPid;
static MRGetClient getClient;
static MRClientBundle clientBundle;
static MRSendCommand sendCommand;
static MRSetElapsed setElapsed;

static dispatch_queue_t queue;
static NSString* lastArtworkId;
static NSString* lastLine;

static void emit(NSDictionary* object) {
	NSData* json = [NSJSONSerialization dataWithJSONObject:object options:0 error:nil];
	if (json == nil) return;
	NSString* line = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
	if ([object[@"type"] isEqual:@"state"]) {
		// Identical states are common (notifications come in bursts).
		if ([line isEqualToString:lastLine]) return;
		lastLine = line;
	}
	fprintf(stdout, "%s\n", line.UTF8String);
	fflush(stdout);
}

static id orNull(id value) { return value ?: [NSNull null]; }

static void refresh(void) {
	getPlaying(queue, ^(Boolean playing) {
		getPid(queue, ^(int pid) {
			getClient(queue, ^(id client) {
				NSString* bundleId = client && clientBundle ? (__bridge NSString*) clientBundle(client) : nil;
				if (bundleId == nil && pid > 0) {
					bundleId = [NSRunningApplication runningApplicationWithProcessIdentifier:pid].bundleIdentifier;
				}

				getInfo(queue, ^(NSDictionary* info) {
					NSData* artwork = info[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
					NSString* artworkId = nil;
					if ([artwork isKindOfClass:[NSData class]] && artwork.length > 0) {
						artworkId = [NSString stringWithFormat:@"%lx-%lu", (unsigned long) artwork.hash, (unsigned long) artwork.length];
						if (![artworkId isEqualToString:lastArtworkId]) {
							lastArtworkId = artworkId;
							emit(@{@"type": @"artwork", @"id": artworkId, @"data": [artwork base64EncodedStringWithOptions:0]});
						}
					}

					NSDate* timestamp = info[@"kMRMediaRemoteNowPlayingInfoTimestamp"];
					emit(@{
						@"type": @"state",
						@"active": info.count > 0 ? @YES : @NO,
						@"playing": playing ? @YES : @NO,
						@"pid": @(pid),
						@"bundleId": orNull(bundleId),
						@"title": orNull(info[@"kMRMediaRemoteNowPlayingInfoTitle"]),
						@"artist": orNull(info[@"kMRMediaRemoteNowPlayingInfoArtist"]),
						@"album": orNull(info[@"kMRMediaRemoteNowPlayingInfoAlbum"]),
						@"duration": orNull(info[@"kMRMediaRemoteNowPlayingInfoDuration"]),
						@"elapsed": orNull(info[@"kMRMediaRemoteNowPlayingInfoElapsedTime"]),
						@"rate": orNull(info[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"]),
						@"timestamp": [timestamp isKindOfClass:[NSDate class]] ? @(timestamp.timeIntervalSince1970) : [NSNull null],
						@"artworkId": orNull(artworkId),
					});
				});
			});
		});
	});
}

static void command(NSString* line) {
	// MRMediaRemoteCommand values.
	NSDictionary<NSString*, NSNumber*>* commands = @{
		@"play": @0, @"pause": @1, @"toggle": @2, @"stop": @3, @"next": @4, @"previous": @5,
	};

	NSArray* words = [line componentsSeparatedByString:@" "];
	if ([words.firstObject isEqualToString:@"seek"] && words.count == 2) {
		setElapsed([words[1] doubleValue]);
	} else if (commands[line] != nil) {
		sendCommand(commands[line].intValue, nil);
	}

	// Some players are slow to report the result of a command.
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), queue, ^{ refresh(); });
}

// Entry point, installed by perl as an XSUB. The arguments are perl's and unused.
// Never returns: the process ends when stdin closes.
__attribute__((visibility("default"))) void qs_mediaremote_main(void* interpreter, void* cv) {
	(void) interpreter;
	(void) cv;

	void* mr = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
	if (mr == NULL) exit(2);

	getInfo = (MRGetInfo) dlsym(mr, "MRMediaRemoteGetNowPlayingInfo");
	getPlaying = (MRGetPlaying) dlsym(mr, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
	getPid = (MRGetPid) dlsym(mr, "MRMediaRemoteGetNowPlayingApplicationPID");
	getClient = (MRGetClient) dlsym(mr, "MRMediaRemoteGetNowPlayingClient");
	clientBundle = (MRClientBundle) dlsym(mr, "MRNowPlayingClientGetBundleIdentifier");
	sendCommand = (MRSendCommand) dlsym(mr, "MRMediaRemoteSendCommand");
	setElapsed = (MRSetElapsed) dlsym(mr, "MRMediaRemoteSetElapsedTime");
	MRRegister registerNotifications = (MRRegister) dlsym(mr, "MRMediaRemoteRegisterForNowPlayingNotifications");

	if (!getInfo || !getPlaying || !getPid || !getClient || !sendCommand || !setElapsed || !registerNotifications) exit(3);

	queue = dispatch_queue_create("quickshell.mediaremote", DISPATCH_QUEUE_SERIAL);
	registerNotifications(queue);

	for (NSString* name in @[
		@"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
		@"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
		@"kMRMediaRemoteNowPlayingApplicationDidChangeNotification",
		@"kMRMediaRemoteNowPlayingApplicationClientStateDidChange",
	]) {
		[NSNotificationCenter.defaultCenter addObserverForName:name
		                                                object:nil
		                                                 queue:nil
		                                            usingBlock:^(NSNotification* note) { (void) note; dispatch_async(queue, ^{ refresh(); }); }];
	}

	dispatch_async(queue, ^{ refresh(); });

	// Commands from Quickshell. EOF means Quickshell is gone.
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		char* buffer = NULL;
		size_t capacity = 0;
		ssize_t length;
		while ((length = getline(&buffer, &capacity, stdin)) > 0) {
			NSString* line = [[NSString alloc] initWithBytes:buffer length:(NSUInteger) length encoding:NSUTF8StringEncoding];
			line = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
			dispatch_async(queue, ^{ command(line); });
		}
		exit(0);
	});

	// MediaRemote notifications are delivered through the main run loop.
	CFRunLoopRun();
	exit(0);
}
