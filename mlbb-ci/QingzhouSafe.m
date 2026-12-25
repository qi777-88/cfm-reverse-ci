// QingzhouSafe.m — 决胜巅峰「轻舟内部」v2 安全模式 dylib
//
// 设计约束（针对 v1 启动闪退）：
//   1. dyld 加载期不调用任何 IL2CPP API，不做任何 dlsym 轮询。
//   2. 不创建后台线程，不读游戏对象 / 静态字段，不强制触发任何类的 .cctor。
//   3. 只在主线程、应用启动完成并存在 keyWindow 后，创建一个独立的覆盖 UIWindow，
//      显示一个「轻舟」悬浮按钮与最小面板，用于验证 dylib 注入与加载链路。
//   4. 除 UIKit / Foundation / QuartzCore 外无其他依赖。

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>

@interface QZRootView : UIView
@end

@implementation QZRootView

// 空白区域不拦截触摸，事件继续传给下层游戏窗口；只有按钮 / 面板区域消费触摸。
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *v = [super hitTest:point withEvent:event];
    return (v == self) ? nil : v;
}

@end

@interface QZSafeViewController : UIViewController
@end

@implementation QZSafeViewController

- (void)loadView {
    QZRootView *root = [[QZRootView alloc] initWithFrame:[UIScreen mainScreen].bounds];
    root.backgroundColor = [UIColor clearColor];
    root.opaque = NO;
    root.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.view = root;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskAll;
}

- (BOOL)prefersStatusBarHidden {
    return YES;
}

@end

@interface QZSafeOverlay : NSObject
+ (void)waitAndInstall;
@end

@implementation QZSafeOverlay

static UIWindow *g_qzWindow = nil;
static UIButton *g_qzButton = nil;
static UIView *g_qzPanel = nil;
static BOOL g_qzInstalled = NO;
static int g_qzTries = 0;

+ (void)togglePanel {
    if (!g_qzPanel) return;
    g_qzPanel.hidden = !g_qzPanel.hidden;
}

+ (UIWindow *)keyWindow {
    UIApplication *app = [UIApplication sharedApplication];
    for (UIWindow *w in app.windows) {
        if (w.isKeyWindow) return w;
    }
    return app.windows.firstObject;
}

+ (UILabel *)labelWithText:(NSString *)text font:(UIFont *)font color:(UIColor *)color {
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectZero];
    l.translatesAutoresizingMaskIntoConstraints = NO;
    l.backgroundColor = [UIColor clearColor];
    l.textColor = color;
    l.font = font;
    l.text = text;
    l.numberOfLines = 0;
    return l;
}

+ (void)installWithKeyWindow:(UIWindow *)key {
    if (g_qzInstalled) return;
    g_qzInstalled = YES;

    UIWindow *win = [[UIWindow alloc] initWithFrame:key.bounds];
    win.windowLevel = UIWindowLevelAlert + 1.0;
    win.backgroundColor = [UIColor clearColor];
    win.opaque = NO;
    win.hidden = YES;
    QZSafeViewController *vc = [[QZSafeViewController alloc] init];
    win.rootViewController = vc;

    UIView *root = vc.view;
    root.frame = win.bounds;
    root.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

    // 悬浮按钮（左上角，避开安全区）
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.translatesAutoresizingMaskIntoConstraints = NO;
    [btn setTitle:@"轻舟" forState:UIControlStateNormal];
    [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightHeavy];
    btn.backgroundColor = [UIColor colorWithRed:0.05 green:0.10 blue:0.20 alpha:0.90];
    btn.layer.cornerRadius = 12.0;
    btn.layer.borderWidth = 1.0;
    btn.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.28].CGColor;
    [btn addTarget:self action:@selector(togglePanel) forControlEvents:UIControlEventTouchUpInside];
    [root addSubview:btn];
    g_qzButton = btn;

    UILayoutGuide *safe = root.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [btn.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:8.0],
        [btn.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8.0],
        [btn.widthAnchor constraintEqualToConstant:78.0],
        [btn.heightAnchor constraintEqualToConstant:36.0],
    ]];

    // 最小面板
    UIView *panel = [[UIView alloc] initWithFrame:CGRectZero];
    panel.translatesAutoresizingMaskIntoConstraints = NO;
    panel.backgroundColor = [UIColor colorWithRed:0.035 green:0.055 blue:0.10 alpha:0.94];
    panel.layer.cornerRadius = 16.0;
    panel.layer.masksToBounds = YES;
    panel.layer.borderWidth = 1.0;
    panel.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
    panel.hidden = YES;
    [root addSubview:panel];
    g_qzPanel = panel;

    UILabel *title = [self labelWithText:@"轻舟内部 · 安全模式"
                                    font:[UIFont systemFontOfSize:17.0 weight:UIFontWeightHeavy]
                                   color:[UIColor whiteColor]];
    UILabel *sub = [self labelWithText:@"v2 · dylib 已加载 · 仅 UI\n本版不读取游戏数据 / 不调用 IL2CPP"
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
        [panel.centerXAnchor constraintEqualToAnchor:root.centerXAnchor],
        [panel.centerYAnchor constraintEqualToAnchor:root.centerYAnchor],
        [panel.widthAnchor constraintEqualToConstant:292.0],
        [panel.heightAnchor constraintEqualToConstant:126.0],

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

    g_qzWindow = win;
    win.hidden = NO; // 不 makeKey，避免抢走游戏窗口的键盘焦点
    NSLog(@"[QZ] overlay installed (safe mode), keyWindow=%@", NSStringFromClass([key class]));
}

+ (void)waitAndInstall {
    if (g_qzInstalled) return;
    UIWindow *key = [self keyWindow];
    if (key && key.bounds.size.width > 0 && key.bounds.size.height > 0) {
        [self installWithKeyWindow:key];
        return;
    }
    if (++g_qzTries > 240) { // 约 60 秒
        NSLog(@"[QZ] overlay install timed out waiting for key window");
        return;
    }
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [weakSelf waitAndInstall];
    });
}

@end

__attribute__((constructor))
static void qz_ctor(void) {
    // dyld 加载期：只投递到主队列。此时不碰 IL2CPP、不建后台线程、不读游戏对象。
    dispatch_async(dispatch_get_main_queue(), ^{
        NSLog(@"[QZ] libqingzhou loaded (safe build)");
        [[NSNotificationCenter defaultCenter]
            addObserverForName:UIApplicationDidFinishLaunchingNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
                        NSLog(@"[QZ] didFinishLaunching");
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                                       dispatch_get_main_queue(), ^{
                            [QZSafeOverlay waitAndInstall];
                        });
                    }];
        // 若 dylib 在启动通知之后才被加载，这条兜底路径同样会安装 UI。
        [QZSafeOverlay waitAndInstall];
    });
}
