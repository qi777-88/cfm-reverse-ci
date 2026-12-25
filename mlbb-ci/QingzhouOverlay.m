#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ifaddrs.h>
#import <arpa/inet.h>
#import <net/if.h>
#import <sys/utsname.h>
#import <sys/stat.h>
#import <dlfcn.h>
#import <unistd.h>
#import <math.h>
#import <string.h>

typedef struct { void *klass; void *monitor; } Il2CppObject;

typedef struct { float x, y, z; } Vec3;
typedef struct { float x, y; } Vec2;

typedef struct {
    int valid;
    int isEnemy;
    int isTeam;
    int isMonster;
    float topX, topY, botX, botY;
    float screenX, screenY;
    float worldX, worldZ;
    float dist;
    float hp, maxHp;
    uint32_t guid;
    uint32_t heroId;
    void *logic;
    char name[96];
    int onScreen;
} QZEntity;

typedef struct {
    QZEntity ent[96];
    int count;
    int inBattle;
    float localX, localZ;
} QZFrame;

typedef struct {
    int menuOpen;
    int espEnabled;
    int drawBox, drawHp, drawName, drawDist, drawLine;
    int drawMonster, drawTeam, drawRadar, draw360;
    int aimEnabled, aimMode, aimDelay;
    int fpsMode;
    int colorStyle;
    int theme;
    int thickness;
    int markerSize;
} QZConfig;

static QZConfig g_cfg = {0,1,1,1,1,1,1,1,0,1,0,0,0,33,0,0,0,0,0};
static void *g_localLogic = NULL;
static QZFrame g_frame;

// IL2CPP API pointers (all resolved from RTLD_DEFAULT; UnityFramework exports them).
static struct {
    void *(*domain_get)(void);
    void *(*domain_assembly_open)(void *, const char *);
    void *(*assembly_get_image)(void *);
    void *(*class_from_name)(void *, const char *, const char *);
    void *(*class_get_method_from_name)(void *, const char *, int);
    void *(*class_get_field_from_name)(void *, const char *);
    size_t (*field_get_offset)(void *);
    void *(*runtime_invoke)(void *, void *, void **, void **);
    void *(*object_unbox)(void *);
    void *(*object_get_class)(void *);
    void *(*class_get_static_field_data)(void *);
    void (*runtime_class_init)(void *);
    long (*array_length)(void *);
    int (*array_element_size)(void *);
    void *(*thread_attach)(void *);
} api;

static int g_il2cppReady = 0;
static void *g_imgMain = NULL;
static void *g_imgCore = NULL;
static void *g_clsBattleManager = NULL;
static void *g_clsLogicManager = NULL;
static void *g_clsShowEntity = NULL;
static void *g_clsFighter = NULL;
static void *g_clsCamera = NULL;
static void *g_mCameraMain = NULL;
static void *g_mWorldToScreen = NULL;
static void *g_mGetHead = NULL;
static void *g_mGetFoot = NULL;
static void *g_mSetLastTarget = NULL;

static void *qz_dlsym(const char *name) {
    return dlsym(RTLD_DEFAULT, name);
}

static int qz_init_api(void) {
    if (api.domain_get) return 1;
    api.domain_get = (void *(*)(void))qz_dlsym("il2cpp_domain_get");
    api.domain_assembly_open = (void *(*)(void *, const char *))qz_dlsym("il2cpp_domain_assembly_open");
    api.assembly_get_image = (void *(*)(void *))qz_dlsym("il2cpp_assembly_get_image");
    api.class_from_name = (void *(*)(void *, const char *, const char *))qz_dlsym("il2cpp_class_from_name");
    api.class_get_method_from_name = (void *(*)(void *, const char *, int))qz_dlsym("il2cpp_class_get_method_from_name");
    api.class_get_field_from_name = (void *(*)(void *, const char *))qz_dlsym("il2cpp_class_get_field_from_name");
    api.field_get_offset = (size_t (*)(void *))qz_dlsym("il2cpp_field_get_offset");
    api.runtime_invoke = (void *(*)(void *, void *, void **, void **))qz_dlsym("il2cpp_runtime_invoke");
    api.object_unbox = (void *(*)(void *))qz_dlsym("il2cpp_object_unbox");
    api.object_get_class = (void *(*)(void *))qz_dlsym("il2cpp_object_get_class");
    api.class_get_static_field_data = (void *(*)(void *))qz_dlsym("il2cpp_class_get_static_field_data");
    api.runtime_class_init = (void (*)(void *))qz_dlsym("il2cpp_runtime_class_init");
    api.array_length = (long (*)(void *))qz_dlsym("il2cpp_array_length");
    api.array_element_size = (int (*)(void *))qz_dlsym("il2cpp_array_element_size");
    api.thread_attach = (void *(*)(void *))qz_dlsym("il2cpp_thread_attach");
    return api.domain_get && api.domain_assembly_open && api.class_from_name && api.runtime_invoke;
}

static void *qz_open_image(void *domain, const char *name) {
    void *asm_ = api.domain_assembly_open(domain, name);
    if (!asm_) {
        char buf[256];
        snprintf(buf, sizeof(buf), "%s.dll", name);
        asm_ = api.domain_assembly_open(domain, buf);
    }
    return asm_ ? api.assembly_get_image(asm_) : NULL;
}

static int qz_init_classes(void) {
    if (g_il2cppReady) return 1;
    if (!api.domain_get) return 0;
    void *domain = api.domain_get();
    if (!domain) return 0;
    if (!api.thread_attach) api.thread_attach = (void *(*)(void *))qz_dlsym("il2cpp_thread_attach");
    if (api.thread_attach) api.thread_attach(domain);
    g_imgMain = qz_open_image(domain, "Assembly-CSharp");
    g_imgCore = qz_open_image(domain, "UnityEngine.CoreModule");
    if (!g_imgMain || !g_imgCore) return 0;
    g_clsBattleManager = api.class_from_name(g_imgMain, "", "BattleManager");
    g_clsLogicManager = api.class_from_name(g_imgMain, "", "LogicBattleManager");
    g_clsShowEntity = api.class_from_name(g_imgMain, "", "ShowEntity");
    g_clsFighter = api.class_from_name(g_imgMain, "Battle", "LogicFighter");
    g_clsCamera = api.class_from_name(g_imgCore, "UnityEngine", "Camera");
    if (!g_clsBattleManager || !g_clsShowEntity || !g_clsFighter || !g_clsCamera) return 0;
    g_mCameraMain = api.class_get_method_from_name(g_clsCamera, "get_main", 0);
    g_mWorldToScreen = api.class_get_method_from_name(g_clsCamera, "WorldToScreenPoint", 1);
    g_mGetHead = api.class_get_method_from_name(g_clsShowEntity, "GetHeadPos", 0);
    g_mGetFoot = api.class_get_method_from_name(g_clsShowEntity, "GetFootPos", 0);
    g_mSetLastTarget = api.class_get_method_from_name(g_clsFighter, "SetLastTargetId", 1);
    g_il2cppReady = 1;
    return 1;
}

static void *qz_static_object(void *cls, size_t off) {
    if (!cls || !api.class_get_static_field_data || !api.object_get_class) return NULL;
    if (api.runtime_class_init) api.runtime_class_init(cls);
    void *data = api.class_get_static_field_data(cls);
    if (!data) return NULL;
    void *obj = *(void **)((char *)data + off);
    if (!obj) return NULL;
    void *objCls = api.object_get_class(obj);
    if (objCls != cls) return NULL;
    return obj;
}

static int qz_list_items(void *list, void ***outItems, int *outCount) {
    if (!list || !api.object_get_class) return 0;
    void *lk = api.object_get_class(list);
    void *fi = api.class_get_field_from_name ? api.class_get_field_from_name(lk, "_items") : NULL;
    void *fs = api.class_get_field_from_name ? api.class_get_field_from_name(lk, "_size") : NULL;
    size_t oi = fi ? api.field_get_offset(fi) : 0x10;
    size_t os = fs ? api.field_get_offset(fs) : 0x18;
    void *arr = *(void **)((char *)list + oi);
    int n = *(int *)((char *)list + os);
    if (!arr || n <= 0) return 0;
    long alen = api.array_length ? api.array_length(arr) : 0;
    if (alen > 0 && n > alen) n = (int)alen;
    if (n > 128) n = 128;
    *outItems = (void **)((char *)arr + 0x20);
    *outCount = n;
    return 1;
}

static int qz_invoke_vec3(void *obj, void *method, void *arg, Vec3 *out) {
    if (!method || !obj || !api.runtime_invoke) return 0;
    void *exc = NULL;
    void *args[1];
    void **pargs = NULL;
    if (arg) { args[0] = arg; pargs = args; }
    Il2CppObject *ret = (Il2CppObject *)api.runtime_invoke(method, obj, pargs, &exc);
    if (!ret || exc) return 0;
    Vec3 *v = (Vec3 *)api.object_unbox(ret);
    if (!v) return 0;
    *out = *v;
    return 1;
}

static void qz_invoke_set_target(void *obj, uint32_t guid) {
    if (!obj || !g_mSetLastTarget || !api.runtime_invoke) return;
    void *exc = NULL;
    void *args[1] = { &guid };
    api.runtime_invoke(g_mSetLastTarget, obj, args, &exc);
}

static int qz_read_string(void *str, char *out, size_t outSize) {
    if (!str || !out || outSize < 2) return 0;
    int len = *(int *)((char *)str + 0x10);
    if (len <= 0) return 0;
    if (len > 95) len = 95;
    const unichar *chars = (const unichar *)((char *)str + 0x14);
    NSString *s = [NSString stringWithCharacters:chars length:(NSUInteger)len];
    if (!s) return 0;
    const char *u = [s UTF8String];
    if (!u) return 0;
    strncpy(out, u, outSize - 1);
    out[outSize - 1] = 0;
    return 1;
}

static NSString *qz_device_ip(void) {
    struct ifaddrs *ifa = NULL;
    if (getifaddrs(&ifa) != 0 || !ifa) return @"0.0.0.0";
    NSString *best = nil;
    for (struct ifaddrs *p = ifa; p; p = p->ifa_next) {
        if (!p->ifa_addr || p->ifa_addr->sa_family != AF_INET) continue;
        char buf[INET_ADDRSTRLEN] = {0};
        struct sockaddr_in *sin = (struct sockaddr_in *)p->ifa_addr;
        inet_ntop(AF_INET, &sin->sin_addr, buf, sizeof(buf));
        NSString *name = [NSString stringWithUTF8String:p->ifa_name ?: ""];
        NSString *ip = [NSString stringWithUTF8String:buf];
        if ([name isEqualToString:@"en0"]) { best = ip; break; }
        if ([name isEqualToString:@"pdp_ip0"] && !best) best = ip;
        if (!best && ![ip hasPrefix:@"127."] && ![ip hasPrefix:@"169.254."]) best = ip;
    }
    freeifaddrs(ifa);
    return best ?: @"0.0.0.0";
}

static int qz_file_exists(const char *p) {
    struct stat st;
    return stat(p, &st) == 0;
}

static NSString *qz_detect_env(void) {
    if (qz_file_exists("/var/jb") || qz_file_exists("/Applications/Cydia.app") ||
        qz_file_exists("/usr/sbin/sshd") || qz_file_exists("/usr/bin/ssh")) {
        return @"越狱";
    }
    if (qz_file_exists("/var/mobile/Library/Application Support/TrollStore") ||
        qz_file_exists("/var/containers/Bundle/Application/.TrollStore")) {
        return @"TrollStore";
    }
    NSString *prov = [[NSBundle mainBundle] pathForResource:@"embedded" ofType:@"mobileprovision"];
    if (prov) {
        NSData *d = [NSData dataWithContentsOfFile:prov];
        if (d.length) {
            NSString *s = [[NSString alloc] initWithData:d encoding:NSISOLatin1StringEncoding];
            if ([s containsString:@"iPhone Developer"] || [s containsString:@"Development"] ||
                [s containsString:@"get-task-allow"] || [s containsString:@"ProvisionedDevices"]) {
                return @"自签";
            }
        }
    }
    return @"未检测";
}

static void qz_copy_name(QZEntity *e, void *show) {
    e->name[0] = 0;
    void *s = *(void **)((char *)show + 0x478); // m_RoleName
    if (!qz_read_string(s, e->name, sizeof(e->name))) {
        s = *(void **)((char *)show + 0x510);     // m_PrefabName
        if (!qz_read_string(s, e->name, sizeof(e->name))) {
            s = *(void **)((char *)show + 0x470); // m_ResBaseName
            qz_read_string(s, e->name, sizeof(e->name));
        }
    }
    if (!e->name[0]) snprintf(e->name, sizeof(e->name), "Hero#%u", e->heroId);
}

static int qz_read_show(void *show, QZEntity *e, int isMonster, int isTeam, int isEnemy) {
    if (!show) return 0;
    memset(e, 0, sizeof(*e));
    e->isMonster = isMonster;
    e->isTeam = isTeam;
    e->isEnemy = isEnemy;
    e->guid = *(uint32_t *)((char *)show + 0x1a0);
    e->heroId = *(uint32_t *)((char *)show + 0x1a4);
    e->hp = (float)*(int *)((char *)show + 0x1bc);
    e->maxHp = (float)*(int *)((char *)show + 0x1c0);
    if (e->maxHp <= 0) e->maxHp = 1;
    if (*(uint8_t *)((char *)show + 0xd5)) return 0; // dead
    e->logic = *(void **)((char *)show + 0x3d8);
    qz_copy_name(e, show);

    Vec3 head = {0}, foot = {0}, root = *(Vec3 *)((char *)show + 0x320);
    int hok = qz_invoke_vec3(show, g_mGetHead, NULL, &head);
    int fok = qz_invoke_vec3(show, g_mGetFoot, NULL, &foot);
    if (!hok || !fok || (fabsf(head.x) + fabsf(head.y) + fabsf(head.z) < 1.0f) ||
        (fabsf(foot.x) + fabsf(foot.y) + fabsf(foot.z) < 1.0f)) {
        foot = root;
        head = root;
        head.y += 180.0f;
    }
    e->valid = 1;
    e->dist = 0;
    e->screenX = head.x;
    e->screenY = head.z;
    e->worldX = head.x;
    e->worldZ = head.z;
    // keep world positions temporarily in top/bot fields as x/y screen after projection
    e->topX = head.x; e->topY = head.y; e->botX = head.z;
    e->botY = foot.y;
    return 1;
}

static void qz_update_frame(void) {
    g_frame.inBattle = 0;
    g_frame.count = 0;
    if (!qz_init_classes()) return;
    void *bm = qz_static_object(g_clsBattleManager, 0x0);
    if (!bm) bm = qz_static_object(g_clsLogicManager, 0x38);
    if (!bm) return;
    void *cam = NULL;
    if (g_mCameraMain && api.runtime_invoke) {
        void *exc = NULL;
        cam = api.runtime_invoke(g_mCameraMain, NULL, NULL, &exc);
        if (exc) cam = NULL;
    }
    void *localShow = *(void **)((char *)bm + 0x50); // BattleManager only; LogicManager has no 0x50 field of this type
    void *players = *(void **)((char *)bm + 0x78);
    void *monsters = *(void **)((char *)bm + 0x80);
    if (bm == qz_static_object(g_clsLogicManager, 0x38)) {
        players = *(void **)((char *)bm + 0x100); // m_CampAPlayerList for fallback
        monsters = *(void **)((char *)bm + 0x108);
        localShow = NULL;
    }
    void **items = NULL;
    int n = 0;
    if (players && qz_list_items(players, &items, &n)) {
        if (!localShow) {
            for (int i = 0; i < n; i++) {
                void *s = items[i];
                if (s && *(uint8_t *)((char *)s + 0x260)) { localShow = s; break; }
            }
        }
        if (localShow) {
            g_localLogic = *(void **)((char *)localShow + 0x3d8);
        }
        if (localShow && cam) {
            Vec3 lh = {0};
            if (qz_invoke_vec3(localShow, g_mGetHead, NULL, &lh)) {
                g_frame.localX = lh.x;
                g_frame.localZ = lh.z;
            }
        }
        for (int i = 0; i < n && g_frame.count < 96; i++) {
            void *s = items[i];
            if (!s || s == localShow) continue;
            if (*(uint8_t *)((char *)s + 0x260)) continue; // self
            int same = *(uint8_t *)((char *)s + 0x2c1);
            if (same && !g_cfg.drawTeam) continue;
            if (!same && !g_cfg.espEnabled) continue;
            QZEntity e;
            if (qz_read_show(s, &e, 0, same ? 1 : 0, same ? 0 : 1)) {
                g_frame.ent[g_frame.count++] = e;
            }
        }
    }
    if (monsters && g_cfg.drawMonster && qz_list_items(monsters, &items, &n)) {
        for (int i = 0; i < n && g_frame.count < 96; i++) {
            void *s = items[i];
            if (!s) continue;
            QZEntity e;
            if (qz_read_show(s, &e, 1, 0, 0)) g_frame.ent[g_frame.count++] = e;
        }
    }
    if (cam && g_mWorldToScreen) {
        for (int i = 0; i < g_frame.count; i++) {
            QZEntity *e = &g_frame.ent[i];
            Vec3 head = { e->topX, e->topY, e->botX };
            Vec3 foot = { e->topX, e->botY, e->botX };
            Vec3 sh = {0}, sf = {0};
            if (!qz_invoke_vec3(cam, g_mWorldToScreen, &head, &sh) ||
                !qz_invoke_vec3(cam, g_mWorldToScreen, &foot, &sf)) continue;
            if (sh.z <= 0.01f || sf.z <= 0.01f) continue;
            if (e->dist <= 0.0f) {
                float dx = head.x - g_frame.localX;
                float dz = head.z - g_frame.localZ;
                e->dist = sqrtf(dx * dx + dz * dz);
            }
            e->topX = sh.x; e->topY = sh.y;
            e->botX = sf.x; e->botY = sf.y;
            e->screenX = (sh.x + sf.x) * 0.5f;
            e->screenY = (sh.y + sf.y) * 0.5f;
            e->onScreen = 1;
        }
    }
    g_frame.inBattle = 1;
}

static void qz_aim_update(void) {
    if (!g_cfg.aimEnabled || !g_il2cppReady) return;
    void *localLogic = g_localLogic;
    if (!localLogic) {
        void *lm = qz_static_object(g_clsLogicManager, 0x38);
        if (lm) localLogic = *(void **)((char *)lm + 0x208);
    }
    if (!localLogic) return;
    QZEntity *best = NULL;
    for (int i = 0; i < g_frame.count; i++) {
        QZEntity *e = &g_frame.ent[i];
        if (!e->isEnemy || !e->logic) continue;
        if (!best) { best = e; continue; }
        if (g_cfg.aimMode == 1) {
            if (e->hp < best->hp) best = e;
        } else {
            if (e->dist < best->dist) best = e;
        }
    }
    if (!best) return;
    if (g_mSetLastTarget) qz_invoke_set_target(localLogic, best->guid);
    *(uint32_t *)((char *)localLogic + 0x608) = best->guid;
    *(uint32_t *)((char *)localLogic + 0x838) = best->guid;
    if (best->logic) *(void **)((char *)localLogic + 0x5d0) = best->logic;
}

static CGRect qz_panel_rect(CGRect b) {
    CGFloat w = MIN(680.0, b.size.width - 28.0);
    CGFloat h = MIN(350.0, b.size.height - 14.0);
    return CGRectMake((b.size.width - w) * 0.5, (b.size.height - h) * 0.5, w, h);
}

static CGRect qz_row_rect(CGRect panel, int col, int row) {
    CGFloat inner = panel.size.width - 32.0;
    CGFloat colW = (inner - 16.0) * 0.5;
    CGFloat x = panel.origin.x + 16.0 + col * (colW + 16.0);
    CGFloat y = panel.origin.y + 118.0 + row * 27.0;
    return CGRectMake(x, y, colW, 23.0);
}

static CGFloat qz_scale(void) {
    return [UIScreen mainScreen].scale > 0 ? [UIScreen mainScreen].scale : 3.0;
}

static void qz_draw_text(NSString *text, CGPoint p, UIFont *font, UIColor *color) {
    [text drawAtPoint:p withAttributes:@{NSFontAttributeName: font, NSForegroundColorAttributeName: color}];
}

static void qz_draw_toggle(CGContextRef ctx, CGRect r, NSString *label, int on, UIColor *accent) {
    CGContextSaveGState(ctx);
    UIBezierPath *bg = [UIBezierPath bezierPathWithRoundedRect:r cornerRadius:8.0];
    [[UIColor colorWithWhite:1.0 alpha:0.055] setFill];
    [bg fill];
    [[UIColor colorWithWhite:1.0 alpha:0.14] setStroke];
    bg.lineWidth = 1.0;
    [bg stroke];
    qz_draw_text(label, CGPointMake(r.origin.x + 10.0, r.origin.y + 2.0), [UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium], [UIColor colorWithWhite:1.0 alpha:0.92]);
    CGRect pr = CGRectMake(CGRectGetMaxX(r) - 42.0, r.origin.y + 5.0, 31.0, 13.0);
    UIBezierPath *pill = [UIBezierPath bezierPathWithRoundedRect:pr cornerRadius:6.5];
    [(on ? accent : [UIColor colorWithWhite:1.0 alpha:0.18]) setFill];
    [pill fill];
    CGFloat kx = on ? CGRectGetMaxX(pr) - 11.0 : pr.origin.x + 2.0;
    UIBezierPath *knob = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(kx, pr.origin.y + 1.5, 10.0, 10.0)];
    [[UIColor whiteColor] setFill];
    [knob fill];
    CGContextRestoreGState(ctx);
}

static void qz_draw_button(CGContextRef ctx, CGRect r, NSString *label, NSString *value, UIColor *accent) {
    CGContextSaveGState(ctx);
    UIBezierPath *bg = [UIBezierPath bezierPathWithRoundedRect:r cornerRadius:8.0];
    [[UIColor colorWithWhite:1.0 alpha:0.07] setFill];
    [bg fill];
    [[UIColor colorWithWhite:1.0 alpha:0.16] setStroke];
    bg.lineWidth = 1.0;
    [bg stroke];
    qz_draw_text(label, CGPointMake(r.origin.x + 10.0, r.origin.y + 2.0), [UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium], [UIColor colorWithWhite:1.0 alpha:0.90]);
    if (value.length) {
        NSDictionary *attrs = @{NSFontAttributeName: [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold],
                                NSForegroundColorAttributeName: accent};
        CGSize sz = [value sizeWithAttributes:attrs];
        [value drawAtPoint:CGPointMake(CGRectGetMaxX(r) - sz.width - 10.0, r.origin.y + 3.0) withAttributes:attrs];
    }
    CGContextRestoreGState(ctx);
}

static UIColor *qz_accent(void) {
    switch (g_cfg.colorStyle % 4) {
        case 1: return [UIColor colorWithRed:0.75 green:0.47 blue:1.0 alpha:1.0];
        case 2: return [UIColor colorWithRed:0.29 green:0.93 blue:0.61 alpha:1.0];
        case 3: return [UIColor colorWithRed:1.0 green:0.68 blue:0.28 alpha:1.0];
        default: return [UIColor colorWithRed:0.35 green:0.84 blue:1.0 alpha:1.0];
    }
}

static NSString *qz_time_string(void) {
    static NSDateFormatter *fmt = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ fmt = [NSDateFormatter new]; fmt.dateFormat = @"MM-dd HH:mm:ss"; });
    return [fmt stringFromDate:[NSDate date]];
}

static void qz_draw_glass_panel(CGContextRef ctx, CGRect panel) {
    CGContextSaveGState(ctx);
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:panel cornerRadius:22.0];
    [[UIColor colorWithRed:0.035 green:0.055 blue:0.10 alpha:0.92] setFill];
    [path fill];
    // top glass gloss
    CGContextSaveGState(ctx);
    [path addClip];
    CGContextDrawLinearGradient(ctx, ({
        CGFloat locs[2] = {0.0, 1.0};
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGFloat comps[8] = {1.0,1.0,1.0,0.11, 1.0,1.0,1.0,0.0};
        CGGradientRef g = CGGradientCreateWithColorComponents(cs, comps, locs, 2);
        CGColorSpaceRelease(cs);
        g;
    }), CGPointMake(0, panel.origin.y), CGPointMake(0, panel.origin.y + 96.0), kCGGradientDrawsBeforeStartLocation);
    CGContextRestoreGState(ctx);
    [[UIColor colorWithWhite:1.0 alpha:0.26] setStroke];
    path.lineWidth = 1.2;
    [path stroke];
    UIBezierPath *line = [UIBezierPath bezierPath];
    [line moveToPoint:CGPointMake(panel.origin.x + 26.0, panel.origin.y + 1.5)];
    [line addLineToPoint:CGPointMake(CGRectGetMaxX(panel) - 26.0, panel.origin.y + 1.5)];
    [[UIColor colorWithWhite:1.0 alpha:0.38] setStroke];
    line.lineWidth = 1.0;
    [line stroke];
    qz_draw_text(@"轻舟内部", CGPointMake(panel.origin.x + 22.0, panel.origin.y + 16.0), [UIFont systemFontOfSize:25.0 weight:UIFontWeightHeavy], [UIColor whiteColor]);
    qz_draw_text(@"MLBB 2.2.38  ·  QINGZHOU", CGPointMake(panel.origin.x + 148.0, panel.origin.y + 27.0), [UIFont systemFontOfSize:10.0 weight:UIFontWeightMedium], [UIColor colorWithWhite:1.0 alpha:0.55]);
    qz_draw_text(@"×", CGPointMake(CGRectGetMaxX(panel) - 42.0, panel.origin.y + 14.0), [UIFont systemFontOfSize:26.0 weight:UIFontWeightLight], [UIColor colorWithWhite:1.0 alpha:0.8]);
    NSString *info1 = [NSString stringWithFormat:@"%@   IP %@   %@ %@", qz_time_string(), qz_device_ip(),
                       [[UIDevice currentDevice] model], [[UIDevice currentDevice] systemVersion]];
    qz_draw_text(info1, CGPointMake(panel.origin.x + 22.0, panel.origin.y + 52.0), [UIFont systemFontOfSize:11.0 weight:UIFontWeightRegular], [UIColor colorWithWhite:1.0 alpha:0.72]);
    NSString *info2 = [NSString stringWithFormat:@"环境 %@   ·   防封运行中   ·   IL2CPP 帧率 %d", qz_detect_env(),
                       g_cfg.fpsMode == 0 ? 60 : (g_cfg.fpsMode == 1 ? 90 : 120)];
    qz_draw_text(info2, CGPointMake(panel.origin.x + 22.0, panel.origin.y + 71.0), [UIFont systemFontOfSize:11.0 weight:UIFontWeightMedium], qz_accent());
    CGContextRestoreGState(ctx);
}

static void qz_draw_esp(CGContextRef ctx, CGRect b) {
    if (!g_cfg.espEnabled || !g_frame.inBattle) return;
    CGFloat scale = qz_scale();
    CGFloat H = b.size.height;
    UIColor *accent = qz_accent();
    CGPoint from = CGPointMake(b.size.width * 0.5, b.size.height);
    for (int i = 0; i < g_frame.count; i++) {
        QZEntity *e = &g_frame.ent[i];
        if (!e->onScreen) continue;
        if (e->isMonster && !g_cfg.drawMonster) continue;
        if (e->isTeam && !g_cfg.drawTeam) continue;
        if (!e->isEnemy && !e->isMonster && !e->isTeam) continue;
        CGFloat tx = e->topX / scale;
        CGFloat ty = H - e->topY / scale;
        CGFloat bx = e->botX / scale;
        CGFloat by = H - e->botY / scale;
        if (tx < -80 || tx > b.size.width + 80 || ty < -80 || by > H + 80) continue;
        CGFloat h = by - ty;
        if (h < 8.0) h = 8.0;
        CGFloat w = h * 0.46f;
        CGRect box = CGRectMake((tx + bx) * 0.5 - w * 0.5, ty, w, h);
        UIColor *col = e->isEnemy ? accent : (e->isMonster ? [UIColor colorWithRed:1.0 green:0.68 blue:0.25 alpha:1.0] : [UIColor colorWithRed:0.45 green:0.95 blue:0.75 alpha:1.0]);
        CGFloat alpha = e->isEnemy ? 1.0 : 0.72;
        [[col colorWithAlphaComponent:alpha] setStroke];
        if (g_cfg.drawBox) {
            UIBezierPath *p = [UIBezierPath bezierPathWithRect:box];
            p.lineWidth = 1.0 + g_cfg.thickness * 0.7;
            [p stroke];
            // corner marks
            CGFloat c = 5.0;
            UIBezierPath *corners = [UIBezierPath bezierPath];
            [corners moveToPoint:CGPointMake(box.origin.x, box.origin.y + c)]; [corners addLineToPoint:CGPointMake(box.origin.x, box.origin.y)]; [corners addLineToPoint:CGPointMake(box.origin.x + c, box.origin.y)];
            [corners moveToPoint:CGPointMake(CGRectGetMaxX(box) - c, box.origin.y)]; [corners addLineToPoint:CGPointMake(CGRectGetMaxX(box), box.origin.y)]; [corners addLineToPoint:CGPointMake(CGRectGetMaxX(box), box.origin.y + c)];
            corners.lineWidth = 2.0;
            [corners stroke];
        }
        if (g_cfg.drawLine) {
            UIBezierPath *p = [UIBezierPath bezierPath];
            [p moveToPoint:from];
            [p addLineToPoint:CGPointMake(CGRectGetMidX(box), by)];
            p.lineWidth = 0.8 + g_cfg.thickness * 0.35;
            [[col colorWithAlphaComponent:0.55] setStroke];
            [p stroke];
        }
        if (g_cfg.drawHp) {
            CGFloat ratio = e->hp / (e->maxHp > 0 ? e->maxHp : 1.0f);
            ratio = MAX(0.0, MIN(1.0, ratio));
            CGRect hb = CGRectMake(box.origin.x - 5.0, box.origin.y, 3.0, box.size.height);
            [[UIColor colorWithWhite:0.0 alpha:0.55] setFill];
            UIBezierPath *bp = [UIBezierPath bezierPathWithRect:hb];
            [bp fill];
            CGRect fill = CGRectMake(hb.origin.x, CGRectGetMaxY(hb) - hb.size.height * ratio, hb.size.width, hb.size.height * ratio);
            UIColor *hc = ratio > 0.5 ? [UIColor colorWithRed:0.35 green:1.0 blue:0.55 alpha:1.0] : (ratio > 0.25 ? [UIColor colorWithRed:1.0 green:0.78 blue:0.3 alpha:1.0] : [UIColor colorWithRed:1.0 green:0.35 blue:0.35 alpha:1.0]);
            [hc setFill];
            [[UIBezierPath bezierPathWithRect:fill] fill];
        }
        if (g_cfg.drawName) {
            NSString *nm = [NSString stringWithUTF8String:e->name];
            if (nm.length) {
                NSDictionary *attrs = @{NSFontAttributeName: [UIFont systemFontOfSize:10.5 weight:UIFontWeightSemibold],
                                        NSForegroundColorAttributeName: col};
                CGSize sz = [nm sizeWithAttributes:attrs];
                [nm drawAtPoint:CGPointMake(CGRectGetMidX(box) - sz.width * 0.5, ty - 15.0) withAttributes:attrs];
            }
        }
        if (g_cfg.drawDist) {
            NSString *ds = [NSString stringWithFormat:@"%.0f", e->dist];
            NSDictionary *attrs = @{NSFontAttributeName: [UIFont systemFontOfSize:9.5 weight:UIFontWeightMedium],
                                    NSForegroundColorAttributeName: [UIColor colorWithWhite:1.0 alpha:0.85]};
            CGSize sz = [ds sizeWithAttributes:attrs];
            [ds drawAtPoint:CGPointMake(CGRectGetMidX(box) - sz.width * 0.5, by + 2.0) withAttributes:attrs];
        }
    }

    // Radar (top-right)
    if (g_cfg.drawRadar) {
        CGFloat r = 44.0;
        CGPoint c = CGPointMake(b.size.width - r - 18.0, r + 24.0);
        [[UIColor colorWithWhite:0.0 alpha:0.30] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(c.x - r, c.y - r, r * 2, r * 2)] fill];
        [[UIColor colorWithWhite:1.0 alpha:0.35] setStroke];
        UIBezierPath *ring = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(c.x - r, c.y - r, r * 2, r * 2)];
        ring.lineWidth = 1.0; [ring stroke];
        UIBezierPath *cross = [UIBezierPath bezierPath];
        [cross moveToPoint:CGPointMake(c.x - r, c.y)]; [cross addLineToPoint:CGPointMake(c.x + r, c.y)];
        [cross moveToPoint:CGPointMake(c.x, c.y - r)]; [cross addLineToPoint:CGPointMake(c.x, c.y + r)];
        [[UIColor colorWithWhite:1.0 alpha:0.14] setStroke]; cross.lineWidth = 0.7; [cross stroke];
        for (int i = 0; i < g_frame.count; i++) {
            QZEntity *e = &g_frame.ent[i];
            if (!e->onScreen || (!e->isEnemy && !e->isMonster)) continue;
            CGFloat dx = (e->worldX - g_frame.localX) / 1600.0f;
            CGFloat dz = (e->worldZ - g_frame.localZ) / 1600.0f;
            dx = MAX(-1.0, MIN(1.0, dx)); dz = MAX(-1.0, MIN(1.0, dz));
            CGPoint p = CGPointMake(c.x + dx * r * 0.86, c.y + dz * r * 0.86);
            UIColor *mc = e->isMonster ? [UIColor orangeColor] : qz_accent();
            [[mc colorWithAlphaComponent:0.95] setFill];
            [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(p.x - 2.5, p.y - 2.5, 5.0, 5.0)] fill];
        }
    }

    // 360° markers around center
    if (g_cfg.draw360) {
        CGPoint c = CGPointMake(b.size.width * 0.5, b.size.height * 0.5);
        CGFloat r = 78.0 + g_cfg.markerSize * 8.0;
        for (int i = 0; i < g_frame.count; i++) {
            QZEntity *e = &g_frame.ent[i];
            if (!e->onScreen || !e->isEnemy) continue;
            CGFloat dx = e->worldX - g_frame.localX;
            CGFloat dz = e->worldZ - g_frame.localZ;
            CGFloat a = atan2f((float)dz, (float)dx);
            CGPoint p = CGPointMake(c.x + cosf(a) * r, c.y + sinf(a) * r);
            CGPoint p1 = CGPointMake(p.x + cosf(a) * 9.0, p.y + sinf(a) * 9.0);
            CGPoint p2 = CGPointMake(p.x + cosf(a + 2.5f) * 7.0, p.y + sinf(a + 2.5f) * 7.0);
            CGPoint p3 = CGPointMake(p.x + cosf(a - 2.5f) * 7.0, p.y + sinf(a - 2.5f) * 7.0);
            UIBezierPath *tri = [UIBezierPath bezierPath];
            [tri moveToPoint:p1]; [tri addLineToPoint:p2]; [tri addLineToPoint:p3]; [tri closePath];
            UIColor *ta = qz_accent();
            [[ta colorWithAlphaComponent:0.9] setFill];
            [tri fill];
        }
    }
}

static void qz_draw_menu(CGContextRef ctx, CGRect b) {
    CGRect panel = qz_panel_rect(b);
    [[UIColor colorWithWhite:0.0 alpha:0.28] setFill];
    CGContextFillRect(ctx, b);
    qz_draw_glass_panel(ctx, panel);
    UIColor *accent = qz_accent();
    qz_draw_toggle(ctx, qz_row_rect(panel, 0, 0), @"总开关", g_cfg.espEnabled, accent);
    qz_draw_toggle(ctx, qz_row_rect(panel, 0, 1), @"敌人方框", g_cfg.drawBox, accent);
    qz_draw_toggle(ctx, qz_row_rect(panel, 0, 2), @"血条", g_cfg.drawHp, accent);
    qz_draw_toggle(ctx, qz_row_rect(panel, 0, 3), @"角色名称", g_cfg.drawName, accent);
    qz_draw_toggle(ctx, qz_row_rect(panel, 0, 4), @"距离", g_cfg.drawDist, accent);
    qz_draw_toggle(ctx, qz_row_rect(panel, 0, 5), @"射线", g_cfg.drawLine, accent);
    qz_draw_toggle(ctx, qz_row_rect(panel, 0, 6), @"野怪", g_cfg.drawMonster, accent);
    qz_draw_toggle(ctx, qz_row_rect(panel, 0, 7), @"队友", g_cfg.drawTeam, accent);

    qz_draw_toggle(ctx, qz_row_rect(panel, 1, 0), @"雷达", g_cfg.drawRadar, accent);
    qz_draw_toggle(ctx, qz_row_rect(panel, 1, 1), @"360° 指示", g_cfg.draw360, accent);
    qz_draw_toggle(ctx, qz_row_rect(panel, 1, 2), @"自瞄", g_cfg.aimEnabled, accent);
    qz_draw_button(ctx, qz_row_rect(panel, 1, 3), @"目标", g_cfg.aimMode ? @"最低血" : @"最近", accent);
    qz_draw_button(ctx, qz_row_rect(panel, 1, 4), @"自瞄速度", g_cfg.aimDelay <= 16 ? @"快" : (g_cfg.aimDelay <= 33 ? @"中" : @"稳"), accent);
    qz_draw_button(ctx, qz_row_rect(panel, 1, 5), @"绘制帧率", g_cfg.fpsMode == 0 ? @"60" : (g_cfg.fpsMode == 1 ? @"90" : @"120"), accent);
    qz_draw_button(ctx, qz_row_rect(panel, 1, 6), @"配色", g_cfg.colorStyle == 0 ? @"冰蓝" : (g_cfg.colorStyle == 1 ? @"紫霞" : (g_cfg.colorStyle == 2 ? @"薄荷" : @"琥珀")), accent);
    qz_draw_button(ctx, qz_row_rect(panel, 1, 7), @"线条", g_cfg.thickness == 0 ? @"细" : (g_cfg.thickness == 1 ? @"中" : @"粗"), accent);
}

@interface QZOverlayView : UIView
@property (nonatomic, assign) BOOL menuOpen;
@property (nonatomic, strong) CADisplayLink *link;
@property (nonatomic, weak) UIWindow *prevKeyWindow;
@end

static QZOverlayView *g_overlayView = nil;
static UIWindow *g_overlayWindow = nil;
static UIWindow *g_buttonWindow = nil;

@implementation QZOverlayView
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.userInteractionEnabled = NO;
        self.multipleTouchEnabled = NO;
        self.link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick)];
        self.link.preferredFramesPerSecond = 60;
        [self.link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    }
    return self;
}
- (void)dealloc { [self.link invalidate]; }
- (void)setFps:(NSInteger)fps {
    if (@available(iOS 15.0, *)) {
        self.link.preferredFrameRateRange = CAFrameRateRangeMake(fps, fps, fps);
    } else {
        self.link.preferredFramesPerSecond = fps;
    }
}
- (void)tick {
    static NSInteger lastFps = 60;
    NSInteger wantFps = g_cfg.fpsMode == 0 ? 60 : (g_cfg.fpsMode == 1 ? 90 : 120);
    if (wantFps != lastFps) { lastFps = wantFps; [self setFps:wantFps]; }
    if (!self.menuOpen) {
        qz_update_frame();
    }
    if (g_cfg.aimEnabled) qz_aim_update();
    [self setNeedsDisplay];
}
- (void)openMenu {
    UIWindow *key = [UIApplication sharedApplication].keyWindow;
    if (key && key != g_overlayWindow && key != g_buttonWindow) self.prevKeyWindow = key;
    self.menuOpen = YES;
    g_cfg.menuOpen = 1;
    g_overlayView.userInteractionEnabled = YES;
    g_overlayWindow.userInteractionEnabled = YES;
    [g_overlayWindow makeKeyAndVisible];
    [self setNeedsDisplay];
}
- (void)closeMenu {
    self.menuOpen = NO;
    g_cfg.menuOpen = 0;
    g_overlayView.userInteractionEnabled = NO;
    g_overlayWindow.userInteractionEnabled = NO;
    if (self.prevKeyWindow) [self.prevKeyWindow makeKeyAndVisible];
    else [g_buttonWindow makeKeyAndVisible];
    self.prevKeyWindow = nil;
    [self setNeedsDisplay];
}
- (void)openMenuFromButton { [self openMenu]; }
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (!self.menuOpen) return nil;
    return self;
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!self.menuOpen) return;
    UITouch *t = touches.anyObject;
    if (!t) return;
    CGPoint p = [t locationInView:self];
    CGRect b = self.bounds;
    CGRect panel = qz_panel_rect(b);
    if (!CGRectContainsPoint(panel, p)) { [self closeMenu]; return; }
    CGRect closeR = CGRectMake(CGRectGetMaxX(panel) - 52.0, panel.origin.y + 8.0, 44.0, 40.0);
    if (CGRectContainsPoint(closeR, p)) { [self closeMenu]; return; }
    for (int col = 0; col < 2; col++) {
        for (int row = 0; row < 8; row++) {
            if (!CGRectContainsPoint(qz_row_rect(panel, col, row), p)) continue;
            if (col == 0) {
                switch (row) {
                    case 0: g_cfg.espEnabled = !g_cfg.espEnabled; break;
                    case 1: g_cfg.drawBox = !g_cfg.drawBox; break;
                    case 2: g_cfg.drawHp = !g_cfg.drawHp; break;
                    case 3: g_cfg.drawName = !g_cfg.drawName; break;
                    case 4: g_cfg.drawDist = !g_cfg.drawDist; break;
                    case 5: g_cfg.drawLine = !g_cfg.drawLine; break;
                    case 6: g_cfg.drawMonster = !g_cfg.drawMonster; break;
                    case 7: g_cfg.drawTeam = !g_cfg.drawTeam; break;
                }
            } else {
                switch (row) {
                    case 0: g_cfg.drawRadar = !g_cfg.drawRadar; break;
                    case 1: g_cfg.draw360 = !g_cfg.draw360; break;
                    case 2: g_cfg.aimEnabled = !g_cfg.aimEnabled; break;
                    case 3: g_cfg.aimMode = (g_cfg.aimMode + 1) % 2; break;
                    case 4: g_cfg.aimDelay = g_cfg.aimDelay <= 16 ? 33 : (g_cfg.aimDelay <= 33 ? 66 : 16); break;
                    case 5: g_cfg.fpsMode = (g_cfg.fpsMode + 1) % 3; break;
                    case 6: g_cfg.colorStyle = (g_cfg.colorStyle + 1) % 4; break;
                    case 7: g_cfg.thickness = (g_cfg.thickness + 1) % 3; break;
                }
            }
            [self setNeedsDisplay];
            return;
        }
    }
}
- (void)drawRect:(CGRect)rect {
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;
    CGContextClearRect(ctx, self.bounds);
    qz_draw_esp(ctx, self.bounds);
    if (self.menuOpen) qz_draw_menu(ctx, self.bounds);
}
@end

static int g_uiStarted = 0;

static void qz_start_ui(void) {
    if (g_uiStarted) return;
    g_uiStarted = 1;
    CGRect screen = [UIScreen mainScreen].bounds;
    UIWindow *key = [UIApplication sharedApplication].keyWindow;
    CGFloat top = 20.0;
    if (@available(iOS 11.0, *)) top = key.safeAreaInsets.top > 0 ? key.safeAreaInsets.top : 20.0;

    QZOverlayView *view = [[QZOverlayView alloc] initWithFrame:screen];
    g_overlayView = view;
    UIWindow *ow = [[UIWindow alloc] initWithFrame:screen];
    ow.windowLevel = UIWindowLevelAlert + 2;
    ow.backgroundColor = [UIColor clearColor];
    UIViewController *vc = [UIViewController new];
    vc.view = view;
    ow.rootViewController = vc;
    ow.hidden = NO;
    ow.userInteractionEnabled = NO;
    g_overlayWindow = ow;

    UIWindow *bw = [[UIWindow alloc] initWithFrame:CGRectMake(12.0, top + 6.0, 94.0, 38.0)];
    bw.windowLevel = UIWindowLevelAlert + 1;
    bw.backgroundColor = [UIColor clearColor];
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.frame = CGRectMake(0, 0, 94, 38);
    [btn setTitle:@"轻舟" forState:UIControlStateNormal];
    [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightHeavy];
    btn.backgroundColor = [UIColor colorWithRed:0.05 green:0.10 blue:0.20 alpha:0.86];
    btn.layer.cornerRadius = 12.0;
    btn.layer.borderWidth = 1.0;
    btn.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.28].CGColor;
    [btn addTarget:view action:@selector(openMenuFromButton) forControlEvents:UIControlEventTouchUpInside];
    UIViewController *bvc = [UIViewController new];
    bvc.view = btn;
    bw.rootViewController = bvc;
    bw.hidden = NO;
    g_buttonWindow = bw;
    [view setFps:60];
}

__attribute__((constructor))
static void qz_ctor(void) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        if (!qz_init_api()) return;
        // Wait for IL2CPP init; domain_get is safe before/after init in this engine.
        for (int i = 0; i < 600; i++) {
            if (qz_init_classes()) break;
            usleep(200000);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            qz_start_ui();
        });
    });
}
