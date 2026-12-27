// Adacik eki. mediaremote-adapter projesinin parçası değildir.
// Bütün oynatıcıları izler ve seçilen uygulamaya komut gönderir.

#import <Foundation/Foundation.h>
#import <dispatch/dispatch.h>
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

typedef void (^SendToAppCompletion)(uint32_t error, CFArrayRef statuses);
typedef bool (*SendToApp)(uint32_t command, CFDictionaryRef options, id origin,
                          CFStringRef bundleIdentifier, uint32_t appOptions,
                          dispatch_queue_t queue,
                          SendToAppCompletion completion);

extern void adapter_sendto_env() {
    int command = getEnvFuncParamIntSafe(@"adapter_sendto", 0, @"command");
    NSString *bundle = getEnvFuncParamSafe(@"adapter_sendto", 1, @"bundle");
    NSURL *url = [NSURL
        fileURLWithPath:
            @"/System/Library/PrivateFrameworks/MediaRemote.framework"];
    CFBundleRef framework =
        CFBundleCreate(kCFAllocatorDefault, (__bridge CFURLRef)url);
    SendToApp send = framework
                         ? (SendToApp)CFBundleGetFunctionPointerForName(
                               framework, CFSTR("MRMediaRemoteSendCommandToApp"))
                         : NULL;
    if (!send || !g_mediaRemote.getLocalOrigin) {
        fail(@"Sending to a specific application is not supported");
        return;
    }
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    send((uint32_t)command, NULL, g_mediaRemote.getLocalOrigin(),
         (__bridge CFStringRef)bundle, 0, g_serialdispatchQueue,
         ^(uint32_t error, CFArrayRef statuses) {
           dispatch_semaphore_signal(done);
         });
    dispatch_semaphore_wait(done,
                            dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC));
}
