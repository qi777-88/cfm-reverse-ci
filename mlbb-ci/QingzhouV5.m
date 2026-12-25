// QingzhouV5.m — 决胜巅峰「轻舟内部」v5
//   * 安全初始化：构造期零 IL2CPP 调用；只在 UIApplicationDidFinishLaunching 之后、主线程上接入 IL2CPP
//   * 可拖动悬浮窗：78x36「轻舟」按钮窗 + 680x350 菜单窗，各自独立拖动（标题栏拖动），位置钳制在屏幕内
//   * ESP：方框 / 血条 / 名称 / 距离 / 射线 / 野怪 / 队友 / 360° 指示
//   * 坐标：优先 GetFootPos/GetHeadPos（Unity Transform 世界坐标），回退 m_vUnityCachePosition(+0x2b0)，
//           最后才用 m_EntityObjPos(+0x320)；每帧用 Camera.pixelWidth/pixelHeight 归一化后映射到 UIKit 点，
//           翻转 y 轴，并在横竖屏像素尺寸不一致时交换宽高
//   * 帧率：按 UIScreen.maximumFramesPerSecond 钳制后再写 CADisplayLink.preferredFrameRateRange，
//           避免 60Hz 设备设置 90/120 触发 NSInvalidArgumentException
//   * 触摸：绘制层是 keyWindow 上的非交互 subview（userInteractionEnabled=NO），按钮/菜单是内容大小的小窗口
//   * 不再调用 il2cpp_runtime_class_init 强跑 cctor；实体读取前做 class 校验（is_assignable_from ShowEntity）

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <ifaddrs.h>
#import <arpa/inet.h>
#import <net/if.h>
#import <math.h>
#import <string.h>
#import <dlfcn.h>

typedef struct { void *klass; void *monitor; } Il2CppObject;
typedef struct { float x, y, z; } Vec3;

typedef struct {
    int valid;
    int isEnemy, isTeam, isMonster, onScreen;
    float topX, topY, botX, botY;   // UIKit points (already /scale, y flipped)
    float worldX, worldZ;
    float dist;
    float hp, maxHp;
    uint32_t guid, heroId;
    char name[64];
} QZEntity;

typedef struct {
    QZEntity ent[64];
    int count;
    int inBattle;
    float localX, localZ;
} QZFrame;

typedef struct {
    int espEnabled;
    int drawBox, drawHp, drawName, drawDist, drawLine;
    int drawMonster, drawTeam, draw360;
    int fpsMode;       // 0=60 1=90 2=120
    int colorStyle;    // 0..3
    int thickness;     // 0..2
} QZConfig;

static QZConfig g_cfg = {
    .espEnabled = 1,
    .drawBox = 1, .drawHp = 1, .drawName = 1, .drawDist = 1, .drawLine = 1,
    .drawMonster = 1, .drawTeam = 0, .draw360 = 1,
    .fpsMode = 0, .colorStyle = 0, .thickness = 0
};
static QZFrame g_frame;
static int g_activeFps = 60;
static int g_camLogOnce = 0;

// ---------------------------------------------------------------------------
// IL2CPP API (resolved lazily, only after launch)
// ---------------------------------------------------------------------------
static struct {
    void *(*domain_get)(void);
    void *(*domain_assembly_open)(void *, const char *);
    void *(*assembly_get_image)(void *);
    void *(*class_from_name)(void *, const char *, const char *);
    void *(*class_get_method_from_name)(void *, const char *, int);
    int (*class_is_assignable_from)(void *, void *);
    void *(*class_get_field_from_name)(void *, const char *);
    size_t (*field_get_offset)(void *);
    void *(*runtime_invoke)(void *, void *, void **, void **);
    void *(*object_unbox)(void *);
    void *(*object_get_class)(void *);
    void *(*class_get_static_field_data)(void *);
    long (*array_length)(void *);
} api;

static int g_il2cppReady = 0;
static int g_inBattleLogged = 0;
static void *g_clsBattleManager = NULL;
static void *g_clsShowEntity = NULL;
static void *g_clsCamera = NULL;
static void *g_mCameraMain = NULL;
static void *g_mWorldToScreen = NULL;
static void *g_mGetHead = NULL;
static void *g_mGetFoot = NULL;
static void *g_mGetPixelWidth = NULL;
static void *g_mGetPixelHeight = NULL;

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
    api.array_length = (long (*)(void *))qz_dlsym("il2cpp_array_length");
    api.class_is_assignable_from = (int (*)(void *, void *))qz_dlsym("il2cpp_class_is_assignable_from");
    return api.domain_get && api.domain_assembly_open && api.class_from_name &&
           api.runtime_invoke && api.object_unbox && api.object_get_class;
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

// MUST only be called from the main thread after UIApplicationDidFinishLaunchingNotification.
static int qz_init_runtime(void) {
    if (g_il2cppReady) return 1;
    if (!qz_init_api()) return 0;
    void *domain = api.domain_get();
    if (!domain) return 0;
    void *imgMain = qz_open_image(domain, "Assembly-CSharp");
    void *imgCore = qz_open_image(domain, "UnityEngine.CoreModule");
    if (!imgMain || !imgCore) return 0;
    g_clsBattleManager = api.class_from_name(imgMain, "", "BattleManager");
    g_clsShowEntity = api.class_from_name(imgMain, "", "ShowEntity");
    g_clsCamera = api.class_from_name(imgCore, "UnityEngine", "Camera");
    if (!g_clsBattleManager || !g_clsShowEntity || !g_clsCamera) {
        NSLog(@"[QZ] class lookup failed bm=%p se=%p cam=%p", g_clsBattleManager, g_clsShowEntity, g_clsCamera);
        return 0;
    }
    g_mCameraMain = api.class_get_method_from_name(g_clsCamera, "get_main", 0);
    g_mWorldToScreen = api.class_get_method_from_name(g_clsCamera, "WorldToScreenPoint", 1);
    g_mGetPixelWidth = api.class_get_method_from_name(g_clsCamera, "get_pixelWidth", 0);
    g_mGetPixelHeight = api.class_get_method_from_name(g_clsCamera, "get_pixelHeight", 0);
    g_mGetHead = api.class_get_method_from_name(g_clsShowEntity, "GetHeadPos", 0);
    g_mGetFoot = api.class_get_method_from_name(g_clsShowEntity, "GetFootPos", 0);
    if (!g_mCameraMain || !g_mWorldToScreen) {
        NSLog(@"[QZ] method lookup failed camMain=%p w2s=%p", g_mCameraMain, g_mWorldToScreen);
        return 0;
    }
    g_il2cppReady = 1;
    NSLog(@"[QZ] il2cpp ready: bm=%p se=%p cam=%p head=%p foot=%p px=%p/%p",
          g_clsBattleManager, g_clsShowEntity, g_clsCamera, g_mGetHead, g_mGetFoot, g_mGetPixelWidth, g_mGetPixelHeight);
    return 1;
}

static int qz_invoke_vec3(void *obj, void *method, void *arg, Vec3 *out) {
    if (!method || !api.runtime_invoke || !api.object_unbox) return 0;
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

static int qz_invoke_int(void *obj, void *method, int *out) {
    if (!method || !api.runtime_invoke || !api.object_unbox || !out) return 0;
    void *exc = NULL;
    Il2CppObject *ret = (Il2CppObject *)api.runtime_invoke(method, obj, NULL, &exc);
    if (!ret || exc) return 0;
    int *v = (int *)api.object_unbox(ret);
    if (!v) return 0;
    *out = *v;
    return 1;
}

static int qz_is_show_entity(void *obj) {
    if (!obj || !api.object_get_class) return 0;
    void *c = api.object_get_class(obj);
    if (!c) return 0;
    if (c == g_clsShowEntity) return 1;
    if (api.class_is_assignable_from) return api.class_is_assignable_from(g_clsShowEntity, c) ? 1 : 0;
    return 0;
}

static void *qz_battle_manager(void) {
    if (!g_clsBattleManager || !api.class_get_static_field_data || !api.object_get_class) return NULL;
    void *data = api.class_get_static_field_data(g_clsBattleManager);
    if (!data) return NULL;
    void *obj = *(void **)((char *)data + 0x0); // BattleManager.Instance (static +0x0)
    if (!obj) return NULL;
    if (api.object_get_class(obj) != g_clsBattleManager) return NULL;
    return obj;
}

static int qz_list_items(void *list, void ***outItems, int *outCount) {
    if (!list || !api.object_get_class) return 0;
    void *lk = api.object_get_class(list);
    if (!lk) return 0;
    void *fi = api.class_get_field_from_name ? api.class_get_field_from_name(lk, "_items") : NULL;
    void *fs = api.class_get_field_from_name ? api.class_get_field_from_name(lk, "_size") : NULL;
    size_t oi = fi && api.field_get_offset ? api.field_get_offset(fi) : 0x10;
    size_t os = fs && api.field_get_offset ? api.field_get_offset(fs) : 0x18;
    if (oi == 0 || oi > 0x40 || os == 0 || os > 0x40) { oi = 0x10; os = 0x18; }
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

static int qz_read_string(void *str, char *out, size_t outSize) {
    if (!str || !out || outSize < 2) return 0;
    int len = *(int *)((char *)str + 0x10);
    if (len <= 0 || len > 31) return 0;
    const unichar *chars = (const unichar *)((char *)str + 0x14);
    NSString *s = [NSString stringWithCharacters:chars length:(NSUInteger)len];
    if (!s) return 0;
    const char *u = [s UTF8String];
    if (!u) return 0;
    strncpy(out, u, outSize - 1);
    out[outSize - 1] = 0;
    return 1;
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

// ---- world position / projection helpers ----
static int qz_vec_finite(Vec3 v) {
    return isfinite(v.x) && isfinite(v.y) && isfinite(v.z);
}
static float qz_vec_dist(Vec3 a, Vec3 b) {
    float dx = a.x - b.x, dy = a.y - b.y, dz = a.z - b.z;
    return sqrtf(dx * dx + dy * dy + dz * dz);
}
static int qz_vec_sane(Vec3 v) {
    if (!qz_vec_finite(v)) return 0;
    if (fabsf(v.x) > 1000000.0f || fabsf(v.y) > 1000000.0f || fabsf(v.z) > 1000000.0f) return 0;
    return (fabsf(v.x) + fabsf(v.y) + fabsf(v.z)) > 1.0f;
}

// ShowEntity Unity 世界根坐标：
//   m_vUnityCachePosition (+0x2b0) 是 Unity_OnUpdate 写入、并同步到 m_EntityTsf.position 的真实世界坐标；
//   m_EntityObjPos (+0x320) 是逻辑/预测坐标，仅作回退。
static int qz_entity_root(void *show, Vec3 *out) {
    Vec3 uni = *(Vec3 *)((char *)show + 0x2b0);   // m_vUnityCachePosition
    if (qz_vec_sane(uni)) { *out = uni; return 1; }
    Vec3 logic = *(Vec3 *)((char *)show + 0x320); // m_EntityObjPos
    if (qz_vec_sane(logic)) { *out = logic; return 1; }
    return 0;
}

// 取模型世界坐标：优先 GetFootPos/GetHeadPos（Transform.get_position，跟随 Unity 模型变换），
// 再用 m_vUnityCachePosition 做基线；任何离基线过远的返回值都视为无效（GetFootPos 在
// ObjectOption 尚未创建时会返回固定的 9999 兜底坐标）。
static int qz_entity_world(void *show, Vec3 *outHead, Vec3 *outFoot) {
    Vec3 cache = {0}, logic = {0}, base = {0};
    int cacheOk = 0, logicOk = 0;
    if (show) {
        cache = *(Vec3 *)((char *)show + 0x2b0);
        logic = *(Vec3 *)((char *)show + 0x320);
        cacheOk = qz_vec_sane(cache);
        logicOk = qz_vec_sane(logic);
    }
    if (!cacheOk && !logicOk) return 0;
    base = cacheOk ? cache : logic;

    Vec3 foot = base;
    Vec3 head = { base.x, base.y + 180.0f, base.z };

    Vec3 f = {0}, h = {0};
    if (g_mGetFoot && qz_invoke_vec3(show, g_mGetFoot, NULL, &f) && qz_vec_sane(f)) {
        // 世界模型根与缓存根应基本重合；超过 600 判定为兜底/异常值
        if (!cacheOk || qz_vec_dist(f, base) < 600.0f) foot = f;
    }
    int headValid = 0;
    if (g_mGetHead && qz_invoke_vec3(show, g_mGetHead, NULL, &h) && qz_vec_sane(h)) {
        float d = qz_vec_dist(h, foot);
        if (d > 15.0f && d < 600.0f && h.y > foot.y + 5.0f) { head = h; headValid = 1; }
    }
    // 头/脚在高度上必须分开；无效则从最终的脚点按人物高度回退
    if (!headValid || head.y <= foot.y + 10.0f) {
        head = foot;
        head.y = foot.y + 180.0f;
    }
    *outFoot = foot;
    *outHead = head;
    return 1;
}

// 相机像素尺寸（WorldToScreenPoint 的坐标系）。拿不到就用 UIScreen 像素尺寸。
static void qz_camera_pixels(void *cam, float viewW, float viewH, float *outPW, float *outPH) {
    float scale = (float)[UIScreen mainScreen].scale;
    if (scale <= 0.0f) scale = 3.0f;
    float pw = viewW * scale, ph = viewH * scale;
    int ipw = 0, iph = 0;
    if (cam && g_mGetPixelWidth && qz_invoke_int(cam, g_mGetPixelWidth, &ipw) && ipw > 0) pw = (float)ipw;
    if (cam && g_mGetPixelHeight && qz_invoke_int(cam, g_mGetPixelHeight, &iph) && iph > 0) ph = (float)iph;
    if (pw <= 1.0f || ph <= 1.0f) { pw = viewW * scale; ph = viewH * scale; }
    // 相机仍是竖屏像素尺寸而 UIKit 已横屏（或反之）时交换，避免整幅画面被压到一侧
    float camAspect = pw / ph;
    float viewAspect = (viewH > 0.0f) ? (viewW / viewH) : camAspect;
    float ratio = camAspect / viewAspect;
    if (ratio > 1.60f || ratio < 0.625f) {
        float t = pw; pw = ph; ph = t;
    }
    *outPW = pw;
    *outPH = ph;
}

// 世界坐标 -> UIKit 点（左上原点）。WorldToScreenPoint 返回像素、左下原点。
static int qz_project_point(void *cam, Vec3 world, float pw, float ph,
                            float viewW, float viewH, BOOL *inFront, float *outX, float *outY) {
    Vec3 sp = {0};
    if (!qz_invoke_vec3(cam, g_mWorldToScreen, &world, &sp)) return 0;
    if (!isfinite(sp.x) || !isfinite(sp.y) || !isfinite(sp.z)) return 0;
    *inFront = (sp.z > 0.01f);
    float u = sp.x / (pw > 1.0f ? pw : 1.0f);
    float v = sp.y / (ph > 1.0f ? ph : 1.0f);
    *outX = u * viewW;
    *outY = viewH - v * viewH;
    return 1;
}

// Read, project and store a ShowEntity. Returns 1 when the entity is alive and collected.
static int qz_collect_show(void *show, QZEntity *e, int isMonster, int isTeam, int isEnemy,
                           void *cam, float pw, float ph, float viewW, float viewH) {
    if (!cam || !g_mWorldToScreen || !qz_is_show_entity(show)) return 0;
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
    qz_copy_name(e, show);

    Vec3 head = {0}, foot = {0};
    if (!qz_entity_world(show, &head, &foot)) return 0;
    e->worldX = foot.x;
    e->worldZ = foot.z;

    float hx = 0, hy = 0, fx = 0, fy = 0;
    BOOL hFront = NO, fFront = NO;
    if (!qz_project_point(cam, head, pw, ph, viewW, viewH, &hFront, &hx, &hy)) return 0;
    if (!qz_project_point(cam, foot, pw, ph, viewW, viewH, &fFront, &fx, &fy)) return 0;
    if (!hFront || !fFront) return 0;
    e->topX = hx;
    e->topY = hy;
    e->botX = fx;
    e->botY = fy;
    // 若头脚投影上下颠倒，按 y 排序，保证方框方向稳定
    if (e->topY > e->botY) {
        float t = e->topY; e->topY = e->botY; e->botY = t;
    }
    e->onScreen = 1;
    e->valid = 1;
    return 1;
}

static void qz_update_frame(float viewW, float viewH) {
    g_frame.inBattle = 0;
    g_frame.count = 0;
    if (!g_il2cppReady) return;
    if (viewW <= 1.0f || viewH <= 1.0f) return;
    void *bm = qz_battle_manager();
    if (!bm) {
        if (g_inBattleLogged) { g_inBattleLogged = 0; NSLog(@"[QZ] battle ended"); }
        return;
    }
    if (!g_inBattleLogged) { g_inBattleLogged = 1; NSLog(@"[QZ] battle detected"); }

    void *localShow = *(void **)((char *)bm + 0x50); // m_LocalPlayerShow
    void *players = *(void **)((char *)bm + 0x78);   // m_ShowPlayers
    void *monsters = *(void **)((char *)bm + 0x80);  // m_ShowMonsters

    void **items = NULL;
    int n = 0;
    if (!localShow && players && qz_list_items(players, &items, &n)) {
        for (int i = 0; i < n; i++) {
            void *s = items[i];
            if (s && qz_is_show_entity(s) && *(uint8_t *)((char *)s + 0x260)) { localShow = s; break; }
        }
    }
    if (localShow && qz_is_show_entity(localShow)) {
        Vec3 lp = {0};
        if (qz_entity_root(localShow, &lp)) {
            g_frame.localX = lp.x;
            g_frame.localZ = lp.z;
        }
    }

    void *cam = NULL;
    void *exc = NULL;
    cam = api.runtime_invoke(g_mCameraMain, NULL, NULL, &exc);
    if (exc) cam = NULL;
    if (!cam) { g_frame.inBattle = 1; return; }

    float pw = 0, ph = 0;
    qz_camera_pixels(cam, viewW, viewH, &pw, &ph);
    if (!g_camLogOnce) {
        g_camLogOnce = 1;
        NSLog(@"[QZ] camera px=%.0fx%.0f view=%.0fx%.0f scale=%.1f", pw, ph, viewW, viewH,
              [UIScreen mainScreen].scale);
    }

    if (players && qz_list_items(players, &items, &n)) {
        for (int i = 0; i < n && g_frame.count < 64; i++) {
            void *s = items[i];
            if (!s || s == localShow) continue;
            if (!qz_is_show_entity(s)) continue;
            if (*(uint8_t *)((char *)s + 0x260)) continue; // self
            int same = *(uint8_t *)((char *)s + 0x2c1);
            if (same && !g_cfg.drawTeam) continue;
            if (!same && !g_cfg.espEnabled) continue;
            QZEntity e;
            if (qz_collect_show(s, &e, 0, same ? 1 : 0, same ? 0 : 1, cam, pw, ph, viewW, viewH)) {
                float dx = e.worldX - g_frame.localX;
                float dz = e.worldZ - g_frame.localZ;
                e.dist = sqrtf(dx * dx + dz * dz);
                g_frame.ent[g_frame.count++] = e;
            }
        }
    }
    if (monsters && g_cfg.drawMonster && qz_list_items(monsters, &items, &n)) {
        for (int i = 0; i < n && g_frame.count < 64; i++) {
            void *s = items[i];
            if (!s || !qz_is_show_entity(s)) continue;
            QZEntity e;
            if (qz_collect_show(s, &e, 1, 0, 0, cam, pw, ph, viewW, viewH)) {
                float dx = e.worldX - g_frame.localX;
                float dz = e.worldZ - g_frame.localZ;
                e.dist = sqrtf(dx * dx + dz * dz);
                g_frame.ent[g_frame.count++] = e;
            }
        }
    }
    g_frame.inBattle = 1;
}

// ---------------------------------------------------------------------------
// UI helpers / drawing
// ---------------------------------------------------------------------------
static CGFloat qz_scale(void) {
    return [UIScreen mainScreen].scale > 0 ? [UIScreen mainScreen].scale : 3.0;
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
    qz_draw_text(label, CGPointMake(r.origin.x + 10.0, r.origin.y + 2.0),
                 [UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium],
                 [UIColor colorWithWhite:1.0 alpha:0.92]);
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
    qz_draw_text(label, CGPointMake(r.origin.x + 10.0, r.origin.y + 2.0),
                 [UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium],
                 [UIColor colorWithWhite:1.0 alpha:0.90]);
    if (value.length) {
        NSDictionary *attrs = @{NSFontAttributeName: [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold],
                                NSForegroundColorAttributeName: accent};
        CGSize sz = [value sizeWithAttributes:attrs];
        [value drawAtPoint:CGPointMake(CGRectGetMaxX(r) - sz.width - 10.0, r.origin.y + 3.0) withAttributes:attrs];
    }
    CGContextRestoreGState(ctx);
}

static CGRect qz_row_rect(CGRect panel, int col, int row) {
    CGFloat inner = panel.size.width - 32.0;
    CGFloat colW = (inner - 16.0) * 0.5;
    CGFloat x = panel.origin.x + 16.0 + col * (colW + 16.0);
    CGFloat y = panel.origin.y + 118.0 + row * 27.0;
    return CGRectMake(x, y, colW, 23.0);
}

static void qz_draw_panel_header(CGContextRef ctx, CGRect panel, int ready, int count) {
    CGContextSaveGState(ctx);
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:panel cornerRadius:22.0];
    [[UIColor colorWithRed:0.035 green:0.055 blue:0.10 alpha:0.94] setFill];
    [path fill];
    CGContextSaveGState(ctx);
    [path addClip];
    CGFloat locs[2] = {0.0, 1.0};
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGFloat comps[8] = {1.0,1.0,1.0,0.11, 1.0,1.0,1.0,0.0};
    CGGradientRef g = CGGradientCreateWithColorComponents(cs, comps, locs, 2);
    CGColorSpaceRelease(cs);
    CGContextDrawLinearGradient(ctx, g, CGPointMake(0, panel.origin.y), CGPointMake(0, panel.origin.y + 96.0), kCGGradientDrawsBeforeStartLocation);
    CGGradientRelease(g);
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
    qz_draw_text(@"轻舟内部", CGPointMake(panel.origin.x + 22.0, panel.origin.y + 16.0),
                 [UIFont systemFontOfSize:25.0 weight:UIFontWeightHeavy], [UIColor whiteColor]);
    qz_draw_text(@"MLBB 2.2.38  ·  QINGZHOU v5", CGPointMake(panel.origin.x + 148.0, panel.origin.y + 27.0),
                 [UIFont systemFontOfSize:10.0 weight:UIFontWeightMedium], [UIColor colorWithWhite:1.0 alpha:0.55]);
    qz_draw_text(@"×", CGPointMake(CGRectGetMaxX(panel) - 42.0, panel.origin.y + 14.0),
                 [UIFont systemFontOfSize:26.0 weight:UIFontWeightLight], [UIColor colorWithWhite:1.0 alpha:0.8]);
    NSString *info1 = [NSString stringWithFormat:@"%@   IP %@   %@ %@", qz_time_string(), qz_device_ip(),
                       [[UIDevice currentDevice] model], [[UIDevice currentDevice] systemVersion]];
    qz_draw_text(info1, CGPointMake(panel.origin.x + 22.0, panel.origin.y + 52.0),
                 [UIFont systemFontOfSize:11.0 weight:UIFontWeightRegular], [UIColor colorWithWhite:1.0 alpha:0.72]);
    NSString *status = ready ? [NSString stringWithFormat:@"ESP 运行中 · 实体 %d", count] : @"运行时等待中";
    NSString *info2 = [NSString stringWithFormat:@"%@   ·   实际帧率 %d", status, g_activeFps];
    qz_draw_text(info2, CGPointMake(panel.origin.x + 22.0, panel.origin.y + 71.0),
                 [UIFont systemFontOfSize:11.0 weight:UIFontWeightMedium], qz_accent());
    CGContextRestoreGState(ctx);
}

static void qz_draw_menu(CGContextRef ctx, CGRect b, int ready, int count) {
    qz_draw_panel_header(ctx, b, ready, count);
    UIColor *accent = qz_accent();
    qz_draw_toggle(ctx, qz_row_rect(b, 0, 0), @"总开关", g_cfg.espEnabled, accent);
    qz_draw_toggle(ctx, qz_row_rect(b, 0, 1), @"敌人方框", g_cfg.drawBox, accent);
    qz_draw_toggle(ctx, qz_row_rect(b, 0, 2), @"血条", g_cfg.drawHp, accent);
    qz_draw_toggle(ctx, qz_row_rect(b, 0, 3), @"角色名称", g_cfg.drawName, accent);
    qz_draw_toggle(ctx, qz_row_rect(b, 0, 4), @"距离", g_cfg.drawDist, accent);
    qz_draw_toggle(ctx, qz_row_rect(b, 0, 5), @"射线", g_cfg.drawLine, accent);
    qz_draw_toggle(ctx, qz_row_rect(b, 0, 6), @"野怪", g_cfg.drawMonster, accent);
    qz_draw_toggle(ctx, qz_row_rect(b, 0, 7), @"队友", g_cfg.drawTeam, accent);

    qz_draw_toggle(ctx, qz_row_rect(b, 1, 0), @"360° 指示", g_cfg.draw360, accent);
    qz_draw_button(ctx, qz_row_rect(b, 1, 1), @"绘制帧率", g_cfg.fpsMode == 0 ? @"60" : (g_cfg.fpsMode == 1 ? @"90" : @"120"), accent);
    qz_draw_button(ctx, qz_row_rect(b, 1, 2), @"配色", g_cfg.colorStyle == 0 ? @"冰蓝" : (g_cfg.colorStyle == 1 ? @"紫霞" : (g_cfg.colorStyle == 2 ? @"薄荷" : @"琥珀")), accent);
    qz_draw_button(ctx, qz_row_rect(b, 1, 3), @"线条", g_cfg.thickness == 0 ? @"细" : (g_cfg.thickness == 1 ? @"中" : @"粗"), accent);
    qz_draw_button(ctx, qz_row_rect(b, 1, 4), @"刷新", @"", accent);
}

static void qz_draw_esp(CGContextRef ctx, CGRect b) {
    if (!g_cfg.espEnabled || !g_frame.inBattle) return;
    CGFloat H = b.size.height;
    UIColor *accent = qz_accent();
    CGPoint from = CGPointMake(b.size.width * 0.5, b.size.height);
    for (int i = 0; i < g_frame.count; i++) {
        QZEntity *e = &g_frame.ent[i];
        if (!e->onScreen) continue;
        if (e->isMonster && !g_cfg.drawMonster) continue;
        if (e->isTeam && !g_cfg.drawTeam) continue;
        if (!e->isEnemy && !e->isMonster && !e->isTeam) continue;
        CGFloat tx = e->topX, ty = e->topY, bx = e->botX, by = e->botY;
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
            [[UIBezierPath bezierPathWithRect:hb] fill];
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

    if (g_cfg.draw360) {
        CGPoint c = CGPointMake(b.size.width * 0.5, b.size.height * 0.5);
        CGFloat r = 78.0;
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
            [[qz_accent() colorWithAlphaComponent:0.9] setFill];
            [tri fill];
        }
    }
}

// ---------------------------------------------------------------------------
// Views
// ---------------------------------------------------------------------------
@interface QZESPView : UIView
@end
@implementation QZESPView
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.userInteractionEnabled = NO;
        self.contentMode = UIViewContentModeRedraw;
    }
    return self;
}
- (void)drawRect:(CGRect)rect {
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;
    CGContextClearRect(ctx, self.bounds);
    qz_draw_esp(ctx, self.bounds);
}
@end

@protocol QZMenuDelegate <NSObject>
- (void)qzMenuToggleRow:(int)col row:(int)row;
- (void)qzMenuClose;
@end

@interface QZMenuView : UIView
@property (nonatomic, weak) id<QZMenuDelegate> delegate;
@end
@implementation QZMenuView
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.contentMode = UIViewContentModeRedraw;
        self.multipleTouchEnabled = NO;
    }
    return self;
}
- (void)drawRect:(CGRect)rect {
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;
    CGContextClearRect(ctx, self.bounds);
    qz_draw_menu(ctx, self.bounds, g_il2cppReady, g_frame.count);
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    UITouch *t = touches.anyObject;
    if (!t) return;
    CGPoint p = [t locationInView:self];
    CGRect b = self.bounds;
    CGRect closeR = CGRectMake(CGRectGetMaxX(b) - 52.0, 8.0, 44.0, 40.0);
    if (CGRectContainsPoint(closeR, p)) { [self.delegate qzMenuClose]; return; }
    for (int col = 0; col < 2; col++) {
        int rows = (col == 0) ? 8 : 5;
        for (int row = 0; row < rows; row++) {
            if (!CGRectContainsPoint(qz_row_rect(b, col, row), p)) continue;
            [self.delegate qzMenuToggleRow:col row:row];
            [self setNeedsDisplay];
            return;
        }
    }
}
@end

// ---------------------------------------------------------------------------
// Overlay controller
// ---------------------------------------------------------------------------
@interface QZOverlay : NSObject <UIGestureRecognizerDelegate, QZMenuDelegate>
+ (instancetype)shared;
- (void)markLaunched;
- (void)start;
@end

@implementation QZOverlay {
    UIWindow *_keyWindow;
    UIWindow *_buttonWin;
    UIWindow *_menuWin;
    UIButton *_button;
    QZMenuView *_menuView;
    QZESPView *_espView;
    UIPanGestureRecognizer *_buttonPan;
    UIPanGestureRecognizer *_menuPan;
    CADisplayLink *_link;
    BOOL _installed;
    BOOL _launched;
    BOOL _btnMoved, _menuMoved;
    CGPoint _btnOrigin, _menuOrigin, _btnStart, _menuStart, _btnTouchStart, _menuTouchStart;
    int _tries;
    int _initThrottle;
    NSInteger _lastFps;
    CFTimeInterval _launchTime;
}

+ (instancetype)shared {
    static QZOverlay *inst;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [[QZOverlay alloc] init]; });
    return inst;
}

- (BOOL)isOurs:(UIWindow *)w {
    return w && (w == _buttonWin || w == _menuWin);
}

- (UIWindow *)gameWindow {
    UIApplication *app = [UIApplication sharedApplication];
    if (!app) return nil;
    for (UIWindow *w in app.windows) {
        if (w.isKeyWindow && ![self isOurs:w]) return w;
    }
    for (UIWindow *w in app.windows) {
        if (![self isOurs:w] && w.windowLevel < UIWindowLevelAlert) return w;
    }
    return nil;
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

- (CGPoint)clampOrigin:(CGPoint)o size:(CGSize)s {
    CGRect b = _keyWindow ? _keyWindow.bounds : [UIScreen mainScreen].bounds;
    CGFloat maxX = MAX(0.0, b.size.width - s.width);
    CGFloat maxY = MAX(0.0, b.size.height - s.height);
    return CGPointMake(MIN(MAX(o.x, 0.0), maxX), MIN(MAX(o.y, 0.0), maxY));
}

- (CGSize)menuSize {
    CGRect b = _keyWindow ? _keyWindow.bounds : [UIScreen mainScreen].bounds;
    return CGSizeMake(MIN(680.0, b.size.width - 24.0), MIN(350.0, b.size.height - 24.0));
}

- (CGPoint)defaultButtonOrigin {
    UIEdgeInsets in = _keyWindow ? _keyWindow.safeAreaInsets : UIEdgeInsetsZero;
    return CGPointMake(in.left + 8.0, in.top + 8.0);
}

- (CGPoint)defaultMenuOrigin {
    CGRect b = _keyWindow ? _keyWindow.bounds : [UIScreen mainScreen].bounds;
    CGSize s = [self menuSize];
    return CGPointMake(round((b.size.width - s.width) * 0.5), round((b.size.height - s.height) * 0.5));
}

- (void)applyButtonOrigin:(CGPoint)o {
    CGSize s = _buttonWin ? _buttonWin.frame.size : CGSizeMake(78.0, 36.0);
    _btnOrigin = [self clampOrigin:o size:s];
    if (_buttonWin) _buttonWin.frame = CGRectMake(_btnOrigin.x, _btnOrigin.y, s.width, s.height);
}

- (void)applyMenuOrigin:(CGPoint)o {
    CGSize s = _menuWin ? _menuWin.frame.size : [self menuSize];
    _menuOrigin = [self clampOrigin:o size:s];
    if (_menuWin) _menuWin.frame = CGRectMake(_menuOrigin.x, _menuOrigin.y, s.width, s.height);
}

- (void)installWithKeyWindow:(UIWindow *)key {
    if (_installed) return;
    _installed = YES;
    _keyWindow = key;

    // ESP 绘制层：挂在游戏 keyWindow 上的非交互 subview，完全不参与触摸命中
    _espView = [[QZESPView alloc] initWithFrame:key.bounds];
    _espView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [key addSubview:_espView];

    // 按钮小窗口（78x36，可拖动）
    _button = [UIButton buttonWithType:UIButtonTypeCustom];
    _button.frame = CGRectMake(0, 0, 78.0, 36.0);
    _button.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_button setTitle:@"轻舟" forState:UIControlStateNormal];
    [_button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    _button.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightHeavy];
    _button.backgroundColor = [UIColor colorWithRed:0.05 green:0.10 blue:0.20 alpha:0.90];
    _button.layer.cornerRadius = 12.0;
    _button.layer.borderWidth = 1.0;
    _button.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.28].CGColor;
    [_button addTarget:self action:@selector(toggleMenu) forControlEvents:UIControlEventTouchUpInside];
    _buttonPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(onButtonPan:)];
    _buttonPan.maximumNumberOfTouches = 1;
    [_button addGestureRecognizer:_buttonPan];

    _btnOrigin = [self defaultButtonOrigin];
    _buttonWin = [self makeWindowWithFrame:CGRectMake(_btnOrigin.x, _btnOrigin.y, 78.0, 36.0) key:key level:UIWindowLevelAlert + 1.0];
    _buttonWin.rootViewController = [self controllerWithView:_button];
    _buttonWin.hidden = NO;

    // 菜单小窗口（680x350 或按屏幕缩小，可拖动标题栏）
    CGSize ms = [self menuSize];
    _menuView = [[QZMenuView alloc] initWithFrame:CGRectMake(0, 0, ms.width, ms.height)];
    _menuView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _menuView.delegate = self;
    UIViewController *mvc = [[UIViewController alloc] init];
    mvc.view = _menuView;
    _menuPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(onMenuPan:)];
    _menuPan.maximumNumberOfTouches = 1;
    _menuPan.delegate = self;
    [_menuView addGestureRecognizer:_menuPan];
    _menuOrigin = [self defaultMenuOrigin];
    _menuWin = [self makeWindowWithFrame:CGRectMake(_menuOrigin.x, _menuOrigin.y, ms.width, ms.height) key:key level:UIWindowLevelAlert + 2.0];
    _menuWin.rootViewController = mvc;
    _menuWin.hidden = YES;

    // 帧率
    _lastFps = 60;
    _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick)];
    _link.preferredFramesPerSecond = 60;
    [_link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onOrientation:)
                                                 name:UIApplicationDidChangeStatusBarOrientationNotification
                                               object:nil];
    NSLog(@"[QZ] overlay installed (v5: esp+menu+drag), keyWindow=%@", NSStringFromClass([key class]));
}

// ---- 拖动 ----
- (void)onButtonPan:(UIPanGestureRecognizer *)g {
    if (!_buttonWin || !_keyWindow) return;
    if (g.state == UIGestureRecognizerStateBegan) {
        _btnStart = _buttonWin.frame.origin;
        _btnTouchStart = [g locationInView:_keyWindow];
    }
    CGPoint p = [g locationInView:_keyWindow];
    [self applyButtonOrigin:CGPointMake(_btnStart.x + (p.x - _btnTouchStart.x),
                                        _btnStart.y + (p.y - _btnTouchStart.y))];
    if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) {
        _btnMoved = YES;
    }
}

- (void)onMenuPan:(UIPanGestureRecognizer *)g {
    if (!_menuWin || !_keyWindow) return;
    if (g.state == UIGestureRecognizerStateBegan) {
        _menuStart = _menuWin.frame.origin;
        _menuTouchStart = [g locationInView:_keyWindow];
    }
    CGPoint p = [g locationInView:_keyWindow];
    [self applyMenuOrigin:CGPointMake(_menuStart.x + (p.x - _menuTouchStart.x),
                                      _menuStart.y + (p.y - _menuTouchStart.y))];
    if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) {
        _menuMoved = YES;
    }
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)t {
    if (g == _menuPan) {
        CGPoint p = [t locationInView:_menuView];
        return p.y < 100.0; // 只允许从标题栏拖动，避免和开关点击冲突
    }
    return YES;
}

- (void)onOrientation:(NSNotification *)n {
    __weak typeof(self) ws = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ [ws relayout]; });
}

- (void)relayout {
    if (!_installed || !_keyWindow) return;
    UIWindow *gw = [self gameWindow];
    if (gw && gw != _keyWindow) {
        _keyWindow = gw;
        [_espView removeFromSuperview];
        _espView.frame = gw.bounds;
        [gw addSubview:_espView];
    }
    CGSize ms = [self menuSize];
    if (_menuWin.frame.size.width != ms.width || _menuWin.frame.size.height != ms.height) {
        _menuWin.frame = CGRectMake(_menuWin.frame.origin.x, _menuWin.frame.origin.y, ms.width, ms.height);
    }
    [self applyButtonOrigin:_btnMoved ? _btnOrigin : [self defaultButtonOrigin]];
    [self applyMenuOrigin:_menuMoved ? _menuOrigin : [self defaultMenuOrigin]];
}

- (void)toggleMenu {
    if (!_menuWin) return;
    [self relayout];
    _menuWin.hidden = !_menuWin.hidden;
    if (!_menuWin.hidden) [_menuView setNeedsDisplay];
}

- (void)qzMenuClose {
    _menuWin.hidden = YES;
}

- (void)qzRefreshRuntime {
    if (!g_il2cppReady) {
        qz_init_runtime();
    }
    [_menuView setNeedsDisplay];
    [_espView setNeedsDisplay];
    NSLog(@"[QZ] refresh: il2cppReady=%d entities=%d", g_il2cppReady, g_frame.count);
}

- (void)qzMenuToggleRow:(int)col row:(int)row {
    if (col < 0 || col > 1 || row < 0) return;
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
            default: break;
        }
        return;
    }
    switch (row) {
        case 0: g_cfg.draw360 = !g_cfg.draw360; break;
        case 1: g_cfg.fpsMode = (g_cfg.fpsMode + 1) % 3; break;
        case 2: g_cfg.colorStyle = (g_cfg.colorStyle + 1) % 4; break;
        case 3: g_cfg.thickness = (g_cfg.thickness + 1) % 3; break;
        case 4: [self qzRefreshRuntime]; break;
        default: break;
    }
}

// ---- 启动 & 主循环 ----
- (void)markLaunched {
    if (_launched) return;
    _launched = YES;
    _launchTime = CACurrentMediaTime();
    NSLog(@"[QZ] didFinishLaunching");
}

- (void)start {
    if (_installed) return;
    UIWindow *key = [self gameWindow];
    if (!key) {
        if (++_tries > 240) { NSLog(@"[QZ] overlay install timed out waiting for key window"); return; }
        __weak typeof(self) ws = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ [ws start]; });
        return;
    }
    [self installWithKeyWindow:key];
    if (!_launched) { _launched = YES; _launchTime = CACurrentMediaTime(); }
}

- (void)tick {
    if (!_installed) return;
    // 1) 运行时就绪后（启动完成 + 1.0s）再接入 IL2CPP；失败则每秒重试一次
    if (!g_il2cppReady) {
        if (_launched && (CACurrentMediaTime() - _launchTime) > 1.0) {
            if (_initThrottle <= 0) {
                _initThrottle = 60;
                qz_init_runtime();
            } else {
                _initThrottle--;
            }
        }
    }
    // 2) 帧率：必须钳制到屏幕实际最大刷新率；60Hz 设备上给 CAFrameRateRange
    //    传 minimum=90/120 会抛 NSInvalidArgumentException 直接闪退。
    NSInteger want = g_cfg.fpsMode == 0 ? 60 : (g_cfg.fpsMode == 1 ? 90 : 120);
    NSInteger maxFps = (NSInteger)[UIScreen mainScreen].maximumFramesPerSecond;
    if (maxFps <= 0) maxFps = 60;
    if (want > maxFps) {
        want = (maxFps >= 90) ? 90 : 60;
    }
    if (want < 60) want = 60;
    if (want > maxFps) want = 60;
    g_activeFps = (int)want;
    if (want != _lastFps) {
        _lastFps = want;
        float f = (float)want;
        if (@available(iOS 15.0, *)) {
            _link.preferredFrameRateRange = CAFrameRateRangeMake(f, f, f);
        } else {
            _link.preferredFramesPerSecond = want;
        }
        NSLog(@"[QZ] fps -> %ld (requested %d, max %ld)",
              (long)want, g_cfg.fpsMode == 0 ? 60 : (g_cfg.fpsMode == 1 ? 90 : 120), (long)maxFps);
    }
    // 3) keyWindow / ESP 层保活
    UIWindow *gw = [self gameWindow];
    if (gw && gw != _keyWindow) {
        _keyWindow = gw;
        [_espView removeFromSuperview];
        _espView.frame = gw.bounds;
        [gw addSubview:_espView];
        [self relayout];
    }
    if (_espView.superview != _keyWindow && _keyWindow) {
        _espView.frame = _keyWindow.bounds;
        [_keyWindow addSubview:_espView];
    }
    // 4) 战局数据 + 重绘
    if (g_il2cppReady) {
        [self refreshBattleState];
    } else if (g_frame.count || g_frame.inBattle) {
        g_frame.count = 0;
        g_frame.inBattle = 0;
    }
    [_espView setNeedsDisplay];
    if (_menuView && !_menuWin.hidden) [_menuView setNeedsDisplay];
}

- (void)refreshBattleState {
    if (!_keyWindow) return;
    CGRect b = _keyWindow.bounds;
    if (b.size.width <= 0 || b.size.height <= 0) return;
    qz_update_frame((float)b.size.width, (float)b.size.height);
}

@end

// ---------------------------------------------------------------------------
// Constructor
// ---------------------------------------------------------------------------
__attribute__((constructor))
static void qz_ctor(void) {
    // dyld 加载期：只投递到主队列；不碰 IL2CPP、不建后台线程、不读游戏对象。
    dispatch_async(dispatch_get_main_queue(), ^{
        NSLog(@"[QZ] libqingzhou loaded (v5)");
        [[NSNotificationCenter defaultCenter]
            addObserverForName:UIApplicationDidFinishLaunchingNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
                        [[QZOverlay shared] markLaunched];
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                                       dispatch_get_main_queue(), ^{
                            [[QZOverlay shared] start];
                        });
                    }];
        [[QZOverlay shared] start];
    });
}
