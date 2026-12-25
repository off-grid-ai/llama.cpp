// The one core on iPhone. Started with a job name (chat, voice, search, hear, picture, video), it runs that engine's own
// program inside the app and writes the answer to Documents/<job>.txt. One job per start, so each begins with free memory.
#import <UIKit/UIKit.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <string>
#include <thread>
#include <vector>

static NSString *docs() { return NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject; }
static NSString *job = @"";
static UITextView *gView; static UIImageView *gPic;
static NSMutableString *gLog = [NSMutableString new];
static void say(NSString *s) {
    @synchronized (gLog) {
        [gLog appendFormat:@"%@\n", s];
        [gLog writeToFile:[docs() stringByAppendingPathComponent:[job stringByAppendingString:@".txt"]] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
    NSString *all = [gLog copy]; dispatch_async(dispatch_get_main_queue(), ^{ gView.text = all; });
}
static int runTool(const char *lib, std::vector<std::string> a) {
    NSString *p = [[NSBundle.mainBundle privateFrameworksPath] stringByAppendingPathComponent:@(lib)];
    void *h = dlopen(p.UTF8String, RTLD_NOW | RTLD_LOCAL | RTLD_FIRST);
    if (!h) { say([NSString stringWithFormat:@"ERR load %s", dlerror()]); return -1; }
    auto fn = (int (*)(int, char **)) dlsym(h, "main");
    if (!fn) { say(@"ERR no main"); return -1; }
    a.insert(a.begin(), lib);
    auto *v = new std::vector<char *>; for (auto &s : a) v->push_back(strdup(s.c_str())); v->push_back(nullptr);
    return fn((int) a.size(), v->data());
}
static void server(std::vector<std::string> a) {
    // MTL0 only: no answer at all if Metal is missing, never a quiet move to the processor.
    for (auto s : {"--port", "18441", "--no-webui", "--device", "MTL0", "-lv", "4"}) a.push_back(s);
    std::thread([a] { say([NSString stringWithFormat:@"ERR server ended rc=%d", runTool("llama-server", a)]); }).detach();
    for (int i = 0; i < 480; i++) {
        NSHTTPURLResponse *__block r; dispatch_semaphore_t s = dispatch_semaphore_create(0);
        [[NSURLSession.sharedSession dataTaskWithURL:[NSURL URLWithString:@"http://127.0.0.1:18441/health"] completionHandler:^(NSData *, NSURLResponse *x, NSError *) { r = (id) x; dispatch_semaphore_signal(s); }] resume];
        dispatch_semaphore_wait(s, DISPATCH_TIME_FOREVER);
        if (r.statusCode == 200) return;
        [NSThread sleepForTimeInterval:0.25];
    }
    say(@"ERR server not ready");
}
static NSData *post(NSString *path, NSDictionary *body) {
    NSMutableURLRequest *q = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:[@"http://127.0.0.1:18441" stringByAppendingString:path]]];
    q.HTTPMethod = @"POST"; q.timeoutInterval = 300; [q setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    q.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    NSData *__block out; dispatch_semaphore_t s = dispatch_semaphore_create(0);
    [[NSURLSession.sharedSession dataTaskWithRequest:q completionHandler:^(NSData *d, NSURLResponse *, NSError *e) { if (e) say([@"ERR " stringByAppendingString:e.localizedDescription]); out = d; dispatch_semaphore_signal(s); }] resume];
    dispatch_semaphore_wait(s, DISPATCH_TIME_FOREVER); return out ?: NSData.data;
}
static NSDictionary *json(NSData *d) { id x = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil]; return [x isKindOfClass:NSDictionary.class] ? x : @{}; }
static void ask(NSString *name, id content) {
    NSDictionary *r = json(post(@"/v1/chat/completions", @{@"messages": @[@{@"role": @"user", @"content": content}], @"max_tokens": @100, @"temperature": @0, @"chat_template_kwargs": @{@"enable_thinking": @NO}}));
    say([NSString stringWithFormat:@"%@: %@\n  writing %.1f tok/s", name, r[@"choices"][0][@"message"][@"content"] ?: r, [r[@"timings"][@"predicted_per_second"] doubleValue]]);
}
static NSArray *embed(NSString *t) { return json(post(@"/v1/embeddings", @{@"input": t}))[@"data"][0][@"embedding"]; }
static double close_(NSArray *a, NSArray *b) { double s = 0, x = 0, y = 0; for (NSUInteger i = 0; i < MIN(a.count, b.count); i++) { double p = [a[i] doubleValue], q = [b[i] doubleValue]; s += p*q; x += p*p; y += q*q; } return s / sqrt(x*y); }

static void work() {
    chdir(docs().UTF8String);
    freopen([job stringByAppendingString:@".out"].UTF8String, "w", stdout); freopen([job stringByAppendingString:@".log"].UTF8String, "w", stderr);
    setvbuf(stdout, nullptr, _IONBF, 0);
    setenv("WHISPER_REQUIRE_GPU", "1", 1); // speech stops if the graphics chip is missing (whisper.patch)
    NSDate *t0 = NSDate.date; auto secs = [&] { return -t0.timeIntervalSinceNow; };
    if ([job isEqual:@"chat"]) {
        server({"-m", "small.gguf", "--mmproj", "mmproj.gguf", "-c", "4096", "-ngl", "99"});
        ask(@"CHAT", @"Explain why the sky is blue in two sentences.");
        NSString *b = [[NSData dataWithContentsOfFile:@"bike.jpg"] base64EncodedStringWithOptions:0];
        ask(@"VISION", @[@{@"type": @"text", @"text": @"What is in this picture? One sentence."}, @{@"type": @"image_url", @"image_url": @{@"url": [@"data:image/jpeg;base64," stringByAppendingString:b ?: @""]}}]);
    } else if ([job isEqual:@"voice"]) {
        server({"-m", "voice.gguf", "-mm", "voice-mm.gguf"});
        NSData *w = post(@"/v1/audio/speech", @{@"input": @"The harbour was quiet before dawn.", @"voice": @"af_heart"});
        [w writeToFile:@"voice.wav" atomically:YES]; say([NSString stringWithFormat:@"VOICE: %lu bytes", (unsigned long) w.length]);
    } else if ([job isEqual:@"search"]) {
        server({"-m", "search.gguf", "--embeddings"});
        NSArray *a = embed(@"a red bicycle"); say([NSString stringWithFormat:@"SEARCH: %.2f against %.2f", close_(a, embed(@"a crimson bike")), close_(a, embed(@"tax return form"))]);
    } else if ([job isEqual:@"hear"]) {
        // jfk.wav, and the voice this phone just made
        int rc = runTool("whisper-cli", {"-m", "tiny.bin", "-nt", "-f", "jfk.wav", "-f", "voice.wav"});
        say([NSString stringWithFormat:@"SPEECH rc=%d: %@", rc, [NSString stringWithContentsOfFile:@"hear.out" encoding:NSUTF8StringEncoding error:nil]]);
    } else if ([job isEqual:@"picture"]) {
        int rc = runTool("sd-cli", {"-m", "sdturbo.gguf", "-p", "a red bicycle leaning on a blue wall, photo", "--steps", "2", "--cfg-scale", "1", "-W", "512", "-H", "512", "-s", "7", "-o", "pic.png"});
        say([NSString stringWithFormat:@"PICTURE rc=%d", rc]);
        dispatch_async(dispatch_get_main_queue(), ^{ gPic.image = [UIImage imageWithContentsOfFile:[docs() stringByAppendingPathComponent:@"pic.png"]]; });
    } else if ([job isEqual:@"video"]) {
        int rc = runTool("sd-cli", {"-M", "vid_gen", "--diffusion-model", "wan.gguf", "--t5xxl", "umt5.gguf", "--tae", "tae.safetensors", "--mmap", "-p", "a red bicycle leaning on a blue wall", "--steps", "8", "--cfg-scale", "1", "--flow-shift", "3", "-W", "256", "-H", "256", "--video-frames", "9", "--fps", "8", "-s", "7", "-o", "clip.avi"});
        say([NSString stringWithFormat:@"VIDEO rc=%d", rc]);
    } else { say(@"Start me with a job name."); return; }
    for (uint32_t i = 0; i < _dyld_image_count(); i++) { NSString *n = @(_dyld_get_image_name(i)).lastPathComponent; if ([n containsString:@"ggml"]) say([@"core: " stringByAppendingString:n]); }
    say([NSString stringWithFormat:@"done in %.1fs", secs()]);
}

@interface App : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation App
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)o {
    app.idleTimerDisabled = YES;
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UIViewController *vc = [UIViewController new]; vc.view.backgroundColor = UIColor.systemBackgroundColor;
    CGRect b = CGRectInset(vc.view.bounds, 16, 64);
    gView = [[UITextView alloc] initWithFrame:CGRectMake(b.origin.x, b.origin.y, b.size.width, b.size.height - b.size.width)];
    gView.editable = NO; gView.font = [UIFont systemFontOfSize:17]; [vc.view addSubview:gView];
    gPic = [[UIImageView alloc] initWithFrame:CGRectMake(b.origin.x, CGRectGetMaxY(b) - b.size.width, b.size.width, b.size.width)]; gPic.contentMode = UIViewContentModeScaleAspectFit; [vc.view addSubview:gPic];
    self.window.rootViewController = vc; [self.window makeKeyAndVisible];
    [NSThread detachNewThreadWithBlock:^{ work(); }];
    return YES;
}
@end
int main(int argc, char **argv) { @autoreleasepool { if (argc > 1) job = @(argv[1]); return UIApplicationMain(argc, argv, nil, NSStringFromClass(App.class)); } }
