// QingzhouSafe.m — 决胜巅峰「轻舟内部」v3 安全模式 dylib
//
// 针对 v1 启动闪退与 v2 覆盖窗挡触摸：
//   1. dyld 加载期不调用任何 IL2CPP API，无 dlsym 轮询，无后台线程。
//   2. v2 的全屏覆盖 UIWindow 在 iOS 26/27 上会吞掉下层窗口触摸（hitTest 返回 nil
//      的窗口级穿透行为已变化）。v3 改为两个“贴合内容大小”的小窗口：
//        - 按钮窗口 78x36，位于左上角安全区；
//        - 面板窗口 292x126，居中，默认隐藏。
//      窗口之外的区域完全没有我们的窗口覆盖，触摸直接落到游戏的 UIWindow。
//   3. 只在主线程、应用启动完成并存在 keyWindow 后安装；不 makeKey，不抢游戏焦点。

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>

static UIWindow *QZKeyWindow(void) {
    UIApplication *app = [UIApplication sharedApplication];
    if (!app) return nil;
    for (UIWindow *w in app.windows) {
        if (w.isKeyWindow) return w;
    }
    return app.windows.firstObject;
}

@interface QZOverlay : NSObject
+ (instancetype)shared;
- (void)start;
- (void)relayout;
- (void)togglePanel;
@end

@implementation QZOverlay {
    UIWindow *_buttonWindow;
    UIWindow *_panelWindow;
    BOOL _installed;
    int _tries;
}

+ (instancetype)shared {
    static QZOverlay *inst;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [[QZOverlay alloc] init]; });
    return inst;
}

- (UIWindow *)makeWindowWithFrame:(CGRect)frame key:(UIWindow *)key level:(CGFloat)level {
    UIWindow *w = nil;
    if (@available(iOS 13.0, *)) {
        if (key.windowScene) {
            w = [[UIWindow alloc] initWithWindowScene:key.windowScene];
            w.frame = frame;
        }
    }
    if (!w) w = [[UIWindow alloc] initWithFrame:frame];
    w.windowLevel = level;
    w.backgroundColor = [UIColor clearColor];
    w.opaque = NO;
    return w;
}

- (UIViewController *)controllerWithView:(UIView *)view {
    UIViewController *vc = [[UIViewController alloc] init];
    vc.view = view;
    return vc;
}

- (CGRect)buttonFrameForWindow:(UIWindow *)key {
    UIEdgeInsets in = key.safeAreaInsets;
    return CGRectMake(in.left + 8.0, in.top + 8.0, 78.0, 36.0);
}

- (CGRect)panelFrameForWindow:(UIWindow *)key {
    CGRect b = key.bounds;
    CGFloat w = MIN(292.0, b.size.width - 24.0);
    CGFloat h = 126.0;
    CGFloat x = round((b.size.width - w) * 0.5);
    CGFloat y = round((b.size.height - h) * 0.5);
    return CGRectMake(x, y, w, h);
}

- (UILabel *)labelWithText:(NSString *)text font:(UIFont *)font color:(UIColor *)color {
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectZero];
    l.translatesAutoresizingMaskIntoConstraints = NO;
    l.backgroundColor = [UIColor clearColor];
    l.textColor = color;
    l.font = font;
    l.text = text;
    l.numberOfLines = 0;
    return l;
}

- (void)installWithKeyWindow:(UIWindow *)key {
    if (_installed) return;
    _installed = YES;

    // ---- 按钮小窗口（78x36，不覆盖游戏其他区域）----
    CGRect bf = [self buttonFrameForWindow:key];
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.frame = CGRectMake(0, 0, bf.size.width, bf.size.height);
    btn.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [btn setTitle:@"轻舟" forState:UIControlStateNormal];
    [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightHeavy];
    btn.backgroundColor = [UIColor colorWithRed:0.05 green:0.10 blue:0.20 alpha:0.90];
    btn.layer.cornerRadius = 12.0;
    btn.layer.borderWidth = 1.0;
    btn.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.28].CGColor;
    [btn addTarget:self action:@selector(togglePanel) forControlEvents:UIControlEventTouchUpInside];

    UIWindow *bw = [self makeWindowWithFrame:bf key:key level:UIWindowLevelAlert + 1.0];
    bw.rootViewController = [self controllerWithView:btn];
    bw.hidden = NO; // 不 makeKeyAndVisible，游戏窗口保持 key
    _buttonWindow = bw;

    // ---- 面板小窗口（292x126，居中，默认隐藏）----
    CGRect pf = [self panelFrameForWindow:key];
    UIView *panel = [[UIView alloc] initWithFrame:CGRectMake(0, 0, pf.size.width, pf.size.height)];
    panel.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    panel.backgroundColor = [UIColor colorWithRed:0.035 green:0.055 blue:0.10 alpha:0.94];
    panel.layer.cornerRadius = 16.0;
    panel.layer.masksToBounds = YES;
    panel.layer.borderWidth = 1.0;
    panel.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;

    UILabel *title = [self labelWithText:@"轻舟内部 · 安全模式"
                                    font:[UIFont systemFontOfSize:17.0 weight:UIFontWeightHeavy]
                                   color:[UIColor whiteColor]];
    UILabel *sub = [self labelWithText:@"v3 · dylib 已加载 · 仅 UI\n本版不读取游戏数据 / 不调用 IL2CPP"
                                  font:[UIFont systemFontOfSize:11.0 weight:UIFontWeightRegular]
                                 color:[UIColor colorWithWhite:1.0 alpha:0.72]];
    UIButton *close = [UIButton buttonWithType:UIButtonTypeCustom];
    close.translatesAutoresizingMaskIntoConstraints = NO;
    [close setTitle:@"×" forState:UIControlStateNormal];
    [close setTitleColor:[UIColor colorWithWhite:1.0 alpha:0.85] forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:22.0 weight:UIFontWeightLight];
    [close addTarget:self action:@selector(togglePanel) forControlEvents:UIControlEventTouchUpInside];

    [panel addSubview:title];
    [panel addSubview:sub];
    [panel addSubview:close];
    [NSLayoutConstraint activateConstraints:@[
        [title.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor constant:16.0],
        [title.topAnchor constraintEqualToAnchor:panel.topAnchor constant:14.0],
        [title.trailingAnchor constraintLessThanOrEqualToAnchor:close.leadingAnchor constant:-8.0],

        [close.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor constant:-8.0],
        [close.topAnchor constraintEqualToAnchor:panel.topAnchor constant:6.0],
        [close.widthAnchor constraintEqualToConstant:32.0],
        [close.heightAnchor constraintEqualToConstant:32.0],

        [sub.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor constant:16.0],
        [sub.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor constant:-16.0],
        [sub.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:8.0],
    ]];

    UIWindow *pw = [self makeWindowWithFrame:pf key:key level:UIWindowLevelAlert + 2.0];
    pw.rootViewController = [self controllerWithView:panel];
    pw.hidden = YES;
    _panelWindow = pw;

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onOrientation:)
                                                 name:UIApplicationDidChangeStatusBarOrientationNotification
                                               object:nil];
    NSLog(@"[QZ] overlay installed (safe mode v3, small windows), keyWindow=%@",
          NSStringFromClass([key class]));
}

- (void)onOrientation:(NSNotification *)note {
    __weak QZOverlay *ws = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [ws relayout];
    });
}

- (void)relayout {
    if (!_installed) return;
    UIWindow *key = QZKeyWindow();
    if (!key) return;
    _buttonWindow.frame = [self buttonFrameForWindow:key];
    _panelWindow.frame = [self panelFrameForWindow:key];
}

- (void)togglePanel {
    if (!_panelWindow) return;
    [self relayout];
    _panelWindow.hidden = !_panelWindow.hidden;
}

- (void)start {
    if (_installed) return;
    UIWindow *key = QZKeyWindow();
    if (key && key.bounds.size.width > 0 && key.bounds.size.height > 0) {
        [self installWithKeyWindow:key];
        return;
    }
    if (++_tries > 240) { // 约 60 秒
        NSLog(@"[QZ] overlay install timed out waiting for key window");
        return;
    }
    __weak QZOverlay *ws = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [ws start];
    });
}

@end

__attribute__((constructor))
static void qz_ctor(void) {
    // dyld 加载期：只投递到主队列。此时不碰 IL2CPP、不建后台线程、不读游戏对象。
    dispatch_async(dispatch_get_main_queue(), ^{
        NSLog(@"[QZ] libqingzhou loaded (safe build v3)");
        [[NSNotificationCenter defaultCenter]
            addObserverForName:UIApplicationDidFinishLaunchingNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
                        NSLog(@"[QZ] didFinishLaunching");
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                                       dispatch_get_main_queue(), ^{
                            [[QZOverlay shared] start];
                        });
                    }];
        // 若 dylib 在启动通知之后才被加载，这条兜底路径同样会安装 UI。
        [[QZOverlay shared] start];
    });
}
