// Adacik eki. mediaremote-adapter projesinin parçası değildir.
// Bütün oynatıcıları izler ve seçilen uygulamaya komut gönderir.

#import <Foundation/Foundation.h>
#import <dispatch/dispatch.h>
#import <signal.h>
#import <unistd.h>

#import "MediaRemoteAdapter.h"
#import "adapter/env.h"
#import "adapter/globals.h"
#import "utility/helpers.h"

NSArray *internal_get_for_bundle(NSString *bundleIdentifier);

// Değiştikçe bütün oynatıcıların listesini tek satır JSON olarak yazar.
extern void adapter_players_env() {
    while (true) {
        @autoreleasepool {
            NSArray *players = internal_get_for_bundle(@"*");
            NSString *line = serializeJsonDictionarySafe(players, false);
            if (line) {
                printOutUnique(line);
            }
        }
        // Adacik kapandıysa geride süreç bırakma.
        if (getppid() == 1) {
            return;
        }
        usleep(700 * 1000);
    }
}

// macOS 27 komutu, adıyla bir uygulamaya gönderilse bile o an öndeki oynatıcıya
// veriyor. Bu yüzden hedef yalnızca bu komut için öne alınır, sonra geri bırakılır.
// Yöntem: github.com/3x-haust/Orbit (MIT), PR 122.
typedef void (*SetOverriddenApplication)(CFStringRef bundleIdentifier);

static SetOverriddenApplication loadOverride(void) {
    NSURL *url = [NSURL
        fileURLWithPath:
            @"/System/Library/PrivateFrameworks/MediaRemote.framework"];
    CFBundleRef framework =
        CFBundleCreate(kCFAllocatorDefault, (__bridge CFURLRef)url);
    return framework
               ? (SetOverriddenApplication)CFBundleGetFunctionPointerForName(
                     framework,
                     CFSTR("MRMediaRemoteSetOverriddenNowPlayingApplication"))
               : NULL;
}

// O an öndeki oynatıcı istenen uygulama mı?
static bool isElected(NSString *app, NSString *client) {
    __block bool matches = false;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    g_mediaRemote.getNowPlayingClient(g_serialdispatchQueue, ^(id elected) {
      if (elected) {
          NSString *own =
              g_mediaRemote.nowPlayingClientGetBundleIdentifier
                  ? (__bridge NSString *)g_mediaRemote
                        .nowPlayingClientGetBundleIdentifier(elected)
                  : nil;
          NSString *parent = nil;
          if ([elected respondsToSelector:@selector(
                                              parentApplicationBundleIdentifier)]) {
              parent = [elected
                  performSelector:@selector(parentApplicationBundleIdentifier)];
          }
          // WebKit yardımcısı birden çok uygulamada ortak, üst uygulama belirler.
          matches = [(parent ?: own) isEqualToString:app];
      }
      dispatch_semaphore_signal(done);
    });
    dispatch_semaphore_wait(
        done, dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC));
    return matches;
}

static bool elect(SetOverriddenApplication override, NSString *identifier,
                  NSString *app, NSString *client) {
    override((__bridge CFStringRef)identifier);
    for (int i = 0; i < 8; i++) {
        usleep(30 * 1000);
        if (isElected(app, client)) {
            return true;
        }
    }
    return false;
}

// Komut -1 ise üçüncü değer mikro saniye olarak sarma konumudur.
extern void adapter_sendto_env() {
    int command = getEnvFuncParamIntSafe(@"adapter_sendto", 0, @"command");
    NSString *app = getEnvFuncParamSafe(@"adapter_sendto", 1, @"app");
    NSString *client = getEnvFuncParamSafe(@"adapter_sendto", 2, @"client");
    NSString *position = getEnvFuncParamSafe(@"adapter_sendto", 3, @"position");
    SetOverriddenApplication override = loadOverride();
    if (!override) {
        printOut(@"unsupported");
        return;
    }
    // Öne alma sistemde kalıcıdır, yarıda kesilip takılı kalmasın.
    signal(SIGTERM, SIG_IGN);
    signal(SIGINT, SIG_IGN);
    signal(SIGHUP, SIG_IGN);
    signal(SIGPIPE, SIG_IGN);

    bool verified = elect(override, app, app, client);
    if (!verified && ![client isEqualToString:app]) {
        verified = elect(override, client, app, client);
        if (!verified) {
            override((__bridge CFStringRef)app);
            usleep(100 * 1000);
        }
    }
    if (command < 0) {
        g_mediaRemote.setElapsedTime([position doubleValue] / 1000000.0);
    } else {
        g_mediaRemote.sendCommand((MRCommand)command, nil);
    }
    usleep(150 * 1000);
    override(NULL);
    // Bırakma isteği yola çıkmadan süreç kapanmasın.
    usleep(50 * 1000);
    printOut(verified ? @"ok" : @"unverified");
}

// Önceki bir çökmeden kalan öne almayı temizler.
extern void adapter_release_env() {
    SetOverriddenApplication override = loadOverride();
    if (override) {
        override(NULL);
        usleep(50 * 1000);
    }
}
