// The one core on iPhone. Started with a job name (chat, voice, search, hear, picture, video, or api for all seven
// through the one API), it runs that engine's own
// program inside the app and writes the answer to Documents/<job>.txt. One job per start, so each begins with free memory.
#import <UIKit/UIKit.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach/mach.h>
#include <os/proc.h>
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
// What the app holds now and how much more iOS lets it take, so a step that is killed for memory shows it.
static NSString *mem() {
    task_vm_info_data_t info; mach_msg_type_number_t n = TASK_VM_INFO_COUNT;
    task_info(mach_task_self(), TASK_VM_INFO, (task_info_t) &info, &n);
    return [NSString stringWithFormat:@"holds %.0f MB, %.0f MB more allowed", info.phys_footprint / 1048576.0, os_proc_available_memory() / 1048576.0];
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
static NSString *gBase = @"http://127.0.0.1:18441";
static NSData *send(NSString *method, NSString *path, NSData *body, NSString *type) {
    NSMutableURLRequest *q = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:[gBase stringByAppendingString:path]]];
    q.HTTPMethod = method; q.timeoutInterval = 900; if (type) [q setValue:type forHTTPHeaderField:@"Content-Type"];
    q.HTTPBody = body;
    NSData *__block out; dispatch_semaphore_t s = dispatch_semaphore_create(0);
    [[NSURLSession.sharedSession dataTaskWithRequest:q completionHandler:^(NSData *d, NSURLResponse *, NSError *e) { if (e) say([@"ERR " stringByAppendingString:e.localizedDescription]); out = d; dispatch_semaphore_signal(s); }] resume];
    dispatch_semaphore_wait(s, DISPATCH_TIME_FOREVER); return out ?: NSData.data;
}
static NSData *post(NSString *path, NSDictionary *body) { return send(@"POST", path, [NSJSONSerialization dataWithJSONObject:body options:0 error:nil], @"application/json"); }
static NSData *get(NSString *path) { return send(@"GET", path, nil, nil); }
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
    } else if ([job isEqual:@"api"]) {
        // The one API (lemond) inside the app: it starts each engine library itself, as it starts programs elsewhere.
        NSString *fw = NSBundle.mainBundle.privateFrameworksPath, *d = docs();
        // A top-level "resources" folder reads as a Mac bundle's Resources to codesign, so lemond's sit one level down.
        setenv("LEMONADE_RESOURCE_ROOT", [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"lemonade"].UTF8String, 1);
        NSString *cache = [d stringByAppendingPathComponent:@"lem/cache"], *cfg = [d stringByAppendingPathComponent:@"lem/cfg"];
        NSString *home = [d stringByAppendingPathComponent:@"lem/home"];
        for (NSString *x in @[cache, cfg, home]) [NSFileManager.defaultManager createDirectoryAtPath:x withIntermediateDirectories:YES attributes:nil error:nil];
        // An app may write only inside its own folders: lemond's home and caches go there (as on Android).
        setenv("HOME", home.UTF8String, 1); setenv("XDG_CACHE_HOME", [home stringByAppendingPathComponent:@".cache"].UTF8String, 1);
        auto at = [&](NSString *f) { return [d stringByAppendingPathComponent:f]; };
        auto bin = [&](NSString *f) { return [fw stringByAppendingPathComponent:f]; };
        NSDictionary *config = @{@"config_version": @2, @"host": @"127.0.0.1", @"port": @13535, @"broadcast": @NO, @"telemetry": @NO,
            @"offline": @YES, @"no_fetch_executables": @YES, @"auto_check_model_updates": @NO, @"auto_update_models": @NO, @"ctx_size": @4096,
            @"websocket_port": @13536,
            @"llamacpp": @{@"backend": @"metal", @"metal_bin": bin(@"llama-server"), @"prefer_system": @NO},
            @"sdcpp": @{@"backend": @"metal", @"metal_bin": bin(@"sd-server")},
            @"whispercpp": @{@"backend": @"metal", @"metal_bin": bin(@"whisper-server")}};
        NSDictionary *models = @{
            @"chat": @{@"checkpoints": @{@"main": at(@"small.gguf"), @"mmproj": at(@"mmproj.gguf")}, @"labels": @[@"custom", @"vision"], @"recipe": @"llamacpp", @"source": @"local_path"},
            @"search": @{@"checkpoint": at(@"search.gguf"), @"labels": @[@"custom", @"embeddings"], @"recipe": @"llamacpp", @"source": @"local_path"},
            @"voice": @{@"checkpoints": @{@"main": at(@"voice.gguf"), @"mmproj": at(@"voice-mm.gguf")}, @"labels": @[@"custom", @"tts"], @"recipe": @"llamacpp", @"source": @"local_path"},
            @"hear": @{@"checkpoint": at(@"tiny.bin"), @"labels": @[@"custom", @"transcription"], @"recipe": @"whispercpp", @"source": @"local_path"},
            @"picture": @{@"checkpoint": at(@"sdturbo.gguf"), @"labels": @[@"custom", @"image"], @"recipe": @"sd-cpp", @"source": @"local_path"},
            @"video": @{@"checkpoints": @{@"main": at(@"wan.gguf"), @"t5xxl": at(@"umt5.gguf"), @"tae": at(@"tae.safetensors")}, @"labels": @[@"custom", @"video"], @"recipe": @"sd-cpp", @"source": @"local_path"}};
        [[NSJSONSerialization dataWithJSONObject:config options:0 error:nil] writeToFile:[cfg stringByAppendingPathComponent:@"config.json"] atomically:YES];
        [[NSJSONSerialization dataWithJSONObject:models options:0 error:nil] writeToFile:[cfg stringByAppendingPathComponent:@"user_models.json"] atomically:YES];
        std::string c = cache.UTF8String, g = cfg.UTF8String;
        std::thread([c, g] { say([NSString stringWithFormat:@"ERR lemond ended rc=%d", runTool("lemond", {"--port", "13535", "--host", "127.0.0.1", "--no-broadcast", c, g})]); }).detach();
        gBase = @"http://127.0.0.1:13535/api";
        BOOL up = NO; for (int i = 0; i < 240 && !up; i++) { up = json(get(@"/v1/health")).count > 0; if (!up) [NSThread sleepForTimeInterval:0.5]; }
        if (!up) { say(@"ERR the one API did not start"); return; }
        say([NSString stringWithFormat:@"API up in %.1fs", secs()]);
        auto lap = [&](NSDate *t) { return -t.timeIntervalSinceNow; };
        auto chat = [&](NSString *name, id content) {
            NSDate *t = NSDate.date;
            NSDictionary *r = json(post(@"/v1/chat/completions", @{@"model": @"chat", @"messages": @[@{@"role": @"user", @"content": content}], @"max_tokens": @100, @"temperature": @0, @"chat_template_kwargs": @{@"enable_thinking": @NO}}));
            say([NSString stringWithFormat:@"%@ %.1fs: %@", name, lap(t), r[@"choices"][0][@"message"][@"content"] ?: r]);
        };
        chat(@"CHAT", @"Explain why the sky is blue in two sentences.");
        NSString *bike = [[NSData dataWithContentsOfFile:@"bike.jpg"] base64EncodedStringWithOptions:0];
        chat(@"VISION", @[@{@"type": @"text", @"text": @"What is in this picture? One sentence."}, @{@"type": @"image_url", @"image_url": @{@"url": [@"data:image/jpeg;base64," stringByAppendingString:bike ?: @""]}}]);
        NSDate *t = NSDate.date;
        auto vec = [&](NSString *x) { return (NSArray *) json(post(@"/v1/embeddings", @{@"model": @"search", @"input": x}))[@"data"][0][@"embedding"]; };
        NSArray *a = vec(@"a red bicycle");
        say([NSString stringWithFormat:@"SEARCH %.1fs: %.2f against %.2f", lap(t), close_(a, vec(@"a crimson bike")), close_(a, vec(@"tax return form"))]);
        t = NSDate.date;
        NSData *w = post(@"/v1/audio/speech", @{@"model": @"voice", @"input": @"Everything here runs on one engine.", @"voice": @"af_heart", @"response_format": @"wav"});
        [w writeToFile:@"api-voice.wav" atomically:YES]; say([NSString stringWithFormat:@"VOICE %.1fs: %lu bytes", lap(t), (unsigned long) w.length]);
        t = NSDate.date;
        NSString *bd = NSUUID.UUID.UUIDString; NSMutableData *m = NSMutableData.data;
        [m appendData:[[NSString stringWithFormat:@"--%@\r\nContent-Disposition: form-data; name=\"model\"\r\n\r\nhear\r\n--%@\r\nContent-Disposition: form-data; name=\"file\"; filename=\"jfk.wav\"\r\nContent-Type: audio/wav\r\n\r\n", bd, bd] dataUsingEncoding:NSUTF8StringEncoding]];
        [m appendData:[NSData dataWithContentsOfFile:@"jfk.wav"] ?: NSData.data];
        [m appendData:[[NSString stringWithFormat:@"\r\n--%@--\r\n", bd] dataUsingEncoding:NSUTF8StringEncoding]];
        NSDictionary *h = json(send(@"POST", @"/v1/audio/transcriptions", m, [@"multipart/form-data; boundary=" stringByAppendingString:bd]));
        say([NSString stringWithFormat:@"HEAR %.1fs: %@", lap(t), h[@"text"] ?: h]);
        post(@"/v1/unload", @{});
        say([@"before picture: " stringByAppendingString:mem()]);
        t = NSDate.date;
        NSDictionary *pic = json(post(@"/v1/images/generations", @{@"model": @"picture", @"prompt": @"a red bicycle leaning on a blue wall, photo", @"size": @"512x512", @"steps": @2, @"cfg_scale": @1, @"seed": @7, @"response_format": @"b64_json"}));
        NSData *png = [[NSData alloc] initWithBase64EncodedString:pic[@"data"][0][@"b64_json"] ?: @"" options:0];
        [png writeToFile:@"api-pic.png" atomically:YES]; say([NSString stringWithFormat:@"PICTURE %.1fs: %lu bytes%@", lap(t), (unsigned long) png.length, png.length ? @"" : [@" " stringByAppendingString:pic.description]]);
        dispatch_async(dispatch_get_main_queue(), ^{ gPic.image = [UIImage imageWithContentsOfFile:[docs() stringByAppendingPathComponent:@"api-pic.png"]]; });
        post(@"/v1/unload", @{});
        say([@"before video: " stringByAppendingString:mem()]);
        t = NSDate.date;
        NSDictionary *v = json(post(@"/v1/videos", @{@"model": @"video", @"prompt": @"a red bicycle leaning on a blue wall", @"width": @256, @"height": @256, @"video_frames": @9, @"fps": @8, @"steps": @8, @"cfg_scale": @1, @"flow_shift": @3, @"seed": @7}));
        NSString *vid = v[@"id"]; NSString *state = v[@"status"] ?: @"none";
        for (int i = 0; vid && i < 900 && ![@[@"completed", @"failed", @"cancelled"] containsObject:state]; i++) { [NSThread sleepForTimeInterval:1]; v = json(get([@"/v1/videos/" stringByAppendingString:vid])); state = v[@"status"] ?: state; }
        NSData *clip = [state isEqual:@"completed"] ? get([NSString stringWithFormat:@"/v1/videos/%@/content", vid]) : NSData.data;
        [clip writeToFile:@"api-clip.webm" atomically:YES];
        say([NSString stringWithFormat:@"VIDEO %.1fs: %@, %lu bytes%@", lap(t), state, (unsigned long) clip.length, clip.length ? @"" : [@" " stringByAppendingString:v.description]]);
        NSDictionary *hl = json(get(@"/v1/health"));
        for (NSDictionary *x in hl[@"all_models_loaded"]) say([NSString stringWithFormat:@"loaded %@ %@ %@", x[@"model_name"], x[@"recipe"], x[@"device"] ?: x[@"backend"] ?: @""]);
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
