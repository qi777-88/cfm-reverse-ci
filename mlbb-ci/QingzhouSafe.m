// QingzhouSafe.m — 决胜巅峰「轻舟内部」v4（安全初始化 + 菜单 + ESP 绘制）
//
// 相对 v3 的变化：
//   1. 构造期零 IL2CPP、零 dlsym、零后台线程；只在主队列注册
//      UIApplicationDidFinishLaunchingNotification，通知到达（或确认 keyWindow
//      已出现）后才解析 IL2CPP 符号并查类。
//   2. 全部逻辑由主线程 CADisplayLink 驱动；不调用 il2cpp_runtime_class_init，
//      BattleManager 静态区为空（类未被游戏初始化）时直接跳过，不强跑 .cctor。
//   3. 列表元素用 il2cpp_class_is_assignable_from(ShowEntity, elementClass) 校验，
//      只在类型确认后按 ShowEntity 偏移读取。
//   4. 绘制层与按钮/面板作为游戏 keyWindow 的 subview：
//        - ESP 绘制层全屏但 userInteractionEnabled = NO，不消费触摸；
//        - 「轻舟」按钮 78x36，只在自身矩形内接收触摸；
//        - 面板只覆盖自身矩形，面板以外的触摸照常落到游戏视图。
//   5. 功能：总开关、方框、血条、名称、距离、射线、野怪、队友、雷达、360° 指示。

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreGraphics/CoreGraphics.h>
#import <dlfcn.h>
#import <math.h>
#import <string.h>
#import <stdint.h>
#import <stdio.h>

#pragma mark - 配置与数据结构

typedef struct { float x, y, z; } QZVec3;

typedef struct {
    int espEnabled;                 // 总开关
    int drawBox, drawHp, drawName, drawDist, drawLine;
    int drawMonster, drawTeam, drawRadar, draw360;
} QZConfig;

static QZConfig g_cfg = {1, 1, 1, 1, 1, 1, 1, 0, 1, 1};

#define QZ_MAX_ENT 96

typedef struct {
    int valid;
    int isEnemy, isTeam, isMonster;
    int onScreen;
    uint32_t guid;
    uint32_t heroId;
    float hp, maxHp, dist;
    float worldX, worldZ;
    QZVec3 headWorld, footWorld;
    float topX, topY, botX, botY;   // WorldToScreenPoint 返回的像素坐标
    char name[96];
} QZEntity;

typedef struct {
    QZEntity ent[QZ_MAX_ENT];
    int count;
    int inBattle;
    float localX, localZ;
} QZFrame;

static QZFrame g_frame;

#pragma mark - IL2CPP API（全部在主线程、启动完成后解析）

static struct {
    void *(*domain_get)(void);
    const void *const *(*domain_get_assemblies)(void *domain, size_t *count);
    void *(*assembly_get_image)(const void *assembly);
    const char *(*image_get_name)(const void *image);
    void *(*class_from_name)(const void *image, const char *ns, const char *name);
    void *(*class_get_method_from_name)(void *klass, const char *name, int argc);
    void *(*class_get_field_from_name)(void *klass, const char *name);
    size_t (*field_get_offset)(void *field);
    void *(*runtime_invoke)(const void *method, void *obj, void **params, void **exc);
    void *(*object_unbox)(void *obj);
    void *(*object_get_class)(void *obj);
    void *(*class_get_static_field_data)(void *klass);
    int (*class_is_assignable_from)(void *klass, void *other);
    const char *(*class_get_name)(void *klass);
    uint32_t (*array_length)(void *arr);
    void *(*thread_attach)(void *domain);
} api;

static int g_api_state = 0;         // 0 未解析 / 1 解析过但缺符号 / 2 全部就绪
static int g_il2cpp_ready = 0;
static int g_battle_logged = 0;

static void *g_domain = NULL;
static void *g_imgMain = NULL;
static void *g_imgCore = NULL;
static void *g_imgMscorlib = NULL;
static void *g_clsBattleManager = NULL;
static void *g_clsShowEntity = NULL;
static void *g_clsCamera = NULL;
static void *g_clsString = NULL;
static void *g_mCameraMain = NULL;
static void *g_mWorldToScreen = NULL;
static void *g_mGetHead = NULL;
static void *g_mGetFoot = NULL;

// 字段偏移：启动后按类名动态查询；查不到时退回 dump 基线值。
static size_t off_bm_instance = 0x0;
static size_t off_bm_localShow = 0x50;
static size_t off_bm_showPlayers = 0x78;
static size_t off_bm_showMonsters = 0x80;
static size_t off_show_death = 0xd5;
static size_t off_show_self = 0x260;
static size_t off_show_sameCamp = 0x2c1;
static size_t off_show_guid = 0x1a0;
static size_t off_show_id = 0x1a4;
static size_t off_show_hp = 0x1bc;
static size_t off_show_hpMax = 0x1c0;
static size_t off_show_pos = 0x320;
static size_t off_show_cachePos = 0x2b0;
static size_t off_show_roleName = 0x478;
static size_t off_show_prefab = 0x510;
static size_t off_show_resBase = 0x470;

static int qz_resolve_api(void) {
    if (g_api_state == 2) return 1;
    g_api_state = 1;
#define QZ_SYM(field, name) do { \
        api.field = dlsym(RTLD_DEFAULT, name); \
        if (!api.field) { NSLog(@"[QZ] dlsym miss %s", name); return 0; } \
    } while (0)
    QZ_SYM(domain_get, "il2cpp_domain_get");
    QZ_SYM(domain_get_assemblies, "il2cpp_domain_get_assemblies");
    QZ_SYM(assembly_get_image, "il2cpp_assembly_get_image");
    QZ_SYM(image_get_name, "il2cpp_image_get_name");
    QZ_SYM(class_from_name, "il2cpp_class_from_name");
    QZ_SYM(class_get_method_from_name, "il2cpp_class_get_method_from_name");
    QZ_SYM(class_get_field_from_name, "il2cpp_class_get_field_from_name");
    QZ_SYM(field_get_offset, "il2cpp_field_get_offset");
    QZ_SYM(runtime_invoke, "il2cpp_runtime_invoke");
    QZ_SYM(object_unbox, "il2cpp_object_unbox");
    QZ_SYM(object_get_class, "il2cpp_object_get_class");
    QZ_SYM(class_get_static_field_data, "il2cpp_class_get_static_field_data");
    QZ_SYM(class_is_assignable_from, "il2cpp_class_is_assignable_from");
    QZ_SYM(class_get_name, "il2cpp_class_get_name");
    QZ_SYM(array_length, "il2cpp_array_length");
    QZ_SYM(thread_attach, "il2cpp_thread_attach");
#undef QZ_SYM
    g_api_state = 2;
    return 1;
}

static size_t qz_field_off(void *cls, const char *name, size_t fallback) {
    if (!cls) return fallback;
    void *f = api.class_get_field_from_name(cls, name);
    if (!f) return fallback;
    return api.field_get_offset(f);
}

static int qz_try_il2cpp_init(void) {
    if (g_il2cpp_ready) return 1;
    if (!qz_resolve_api()) return 0;

    void *domain = api.domain_get();
    if (!domain) return 0;

    size_t count = 0;
    const void *const *asms = api.domain_get_assemblies(domain, &count);
    if (!asms || count == 0 || count > 512) return 0;

    void *imgMain = NULL, *imgCore = NULL, *imgMs = NULL;
    for (size_t i = 0; i < count; i++) {
        if (!asms[i]) continue;
        void *img = api.assembly_get_image(asms[i]);
        const char *n = img ? api.image_get_name(img) : NULL;
        if (!n) continue;
        if (!strcmp(n, "Assembly-CSharp.dll")) imgMain = img;
        else if (!strcmp(n, "UnityEngine.CoreModule.dll")) imgCore = img;
        else if (!strcmp(n, "mscorlib.dll")) imgMs = img;
    }
    if (!imgMain || !imgCore || !imgMs) return 0;

    // 主线程已在 IL2CPP 运行时内活动，附加是幂等的。
    api.thread_attach(domain);
    g_domain = domain;
    g_imgMain = imgMain;
    g_imgCore = imgCore;
    g_imgMscorlib = imgMs;

    g_clsBattleManager = api.class_from_name(imgMain, "", "BattleManager");
    g_clsShowEntity = api.class_from_name(imgMain, "", "ShowEntity");
    g_clsCamera = api.class_from_name(imgCore, "UnityEngine", "Camera");
    g_clsString = api.class_from_name(imgMs, "System", "String");
    if (!g_clsBattleManager || !g_clsShowEntity || !g_clsCamera || !g_clsString) {
        NSLog(@"[QZ] class lookup incomplete: bm=%p show=%p cam=%p str=%p",
              g_clsBattleManager, g_clsShowEntity, g_clsCamera, g_clsString);
        return 0;
    }

    g_mCameraMain = api.class_get_method_from_name(g_clsCamera, "get_main", 0);
    g_mWorldToScreen = api.class_get_method_from_name(g_clsCamera, "WorldToScreenPoint", 1);
    g_mGetHead = api.class_get_method_from_name(g_clsShowEntity, "GetHeadPos", 0);
    g_mGetFoot = api.class_get_method_from_name(g_clsShowEntity, "GetFootPos", 0);
    if (!g_mCameraMain || !g_mWorldToScreen || !g_mGetHead || !g_mGetFoot) {
        NSLog(@"[QZ] method lookup incomplete: main=%p w2s=%p head=%p foot=%p",
              g_mCameraMain, g_mWorldToScreen, g_mGetHead, g_mGetFoot);
        return 0;
    }

    off_bm_instance = qz_field_off(g_clsBattleManager, "Instance", 0x0);
    off_bm_localShow = qz_field_off(g_clsBattleManager, "m_LocalPlayerShow", 0x50);
    off_bm_showPlayers = qz_field_off(g_clsBattleManager, "m_ShowPlayers", 0x78);
    off_bm_showMonsters = qz_field_off(g_clsBattleManager, "m_ShowMonsters", 0x80);

    off_show_death = qz_field_off(g_clsShowEntity, "m_bDeath", 0xd5);
    off_show_self = qz_field_off(g_clsShowEntity, "m_bSelf", 0x260);
    off_show_sameCamp = qz_field_off(g_clsShowEntity, "m_bSameCampType", 0x2c1);
    off_show_guid = qz_field_off(g_clsShowEntity, "m_uGuid", 0x1a0);
    off_show_id = qz_field_off(g_clsShowEntity, "m_ID", 0x1a4);
    off_show_hp = qz_field_off(g_clsShowEntity, "m_Hp", 0x1bc);
    off_show_hpMax = qz_field_off(g_clsShowEntity, "m_HpMax", 0x1c0);
    off_show_pos = qz_field_off(g_clsShowEntity, "m_EntityObjPos", 0x320);
    off_show_cachePos = qz_field_off(g_clsShowEntity, "m_vUnityCachePosition", 0x2b0);
    off_show_roleName = qz_field_off(g_clsShowEntity, "m_RoleName", 0x478);
    off_show_prefab = qz_field_off(g_clsShowEntity, "m_PrefabName", 0x510);
    off_show_resBase = qz_field_off(g_clsShowEntity, "m_ResBaseName", 0x470);

    g_il2cpp_ready = 1;
    NSLog(@"[QZ] il2cpp ready (assemblies=%zu)", count);
    return 1;
}

static int qz_is_a(void *obj, void *cls) {
    if (!obj || !cls || (((uintptr_t)obj) & 7)) return 0;
    void *oc = api.object_get_class(obj);
    if (!oc) return 0;
    return api.class_is_assignable_from(cls, oc) ? 1 : 0;
}

static void *qz_static_object(void *cls, size_t off) {
    if (!cls) return NULL;
    // 只读已初始化的静态区；为 NULL 说明游戏尚未跑过该类的 .cctor，直接跳过。
    void *data = api.class_get_static_field_data(cls);
    if (!data) return NULL;
    void *obj = *(void **)((char *)data + off);
    if (!qz_is_a(obj, cls)) return NULL;
    return obj;
}

// 校验 list 类型与 _items 数组，返回元素数组首地址与数量（数组元素仍由调用方逐项校验）。
static int qz_list_items(void *list, void ***outItems, int *outCount) {
    if (!list || (((uintptr_t)list) & 7)) return 0;
    void *cls = api.object_get_class(list);
    if (!cls) return 0;
    const char *cn = api.class_get_name(cls);
    if (!cn || strcmp(cn, "List`1") != 0) return 0;
    void *fi = api.class_get_field_from_name(cls, "_items");
    void *fs = api.class_get_field_from_name(cls, "_size");
    if (!fi || !fs) return 0;
    size_t oi = api.field_get_offset(fi);
    size_t os = api.field_get_offset(fs);
    void *arr = *(void **)((char *)list + oi);
    int n = *(int *)((char *)list + os);
    if (!arr || n <= 0) return 0;
    if (((uintptr_t)arr) & 7) return 0;
    uint32_t alen = api.array_length(arr);
    if (alen == 0) return 0;
    if ((uint32_t)n > alen) n = (int)alen;
    if (n > 128) n = 128;
    *outItems = (void **)((char *)arr + 0x20);
    *outCount = n;
    return 1;
}

static int qz_invoke_vec3(void *obj, void *method, void *arg, QZVec3 *out) {
    if (!method || !obj || !out) return 0;
    void *exc = NULL;
    void *args[1];
    void **pargs = NULL;
    if (arg) { args[0] = arg; pargs = args; }
    void *ret = api.runtime_invoke(method, obj, pargs, &exc);
    if (exc || !ret) return 0;
    QZVec3 *v = (QZVec3 *)api.object_unbox(ret);
    if (!v) return 0;
    if (!isfinite(v->x) || !isfinite(v->y) || !isfinite(v->z)) return 0;
    if (fabsf(v->x) > 1.0e7f || fabsf(v->y) > 1.0e7f || fabsf(v->z) > 1.0e7f) return 0;
    *out = *v;
    return 1;
}

static void *qz_invoke_static_object(void *method) {
    if (!method) return NULL;
    void *exc = NULL;
    void *ret = api.runtime_invoke(method, NULL, NULL, &exc);
    if (exc) return NULL;
    return ret;
}

// 读取 Il2CppString：先校验对象是 System.String，再读 length(+0x10) 与 UTF-16 字符(+0x14)。
static int qz_read_string(void *str, char *out, size_t outSize) {
    if (!out || outSize < 2) return 0;
    out[0] = 0;
    if (!str || !g_clsString || (((uintptr_t)str) & 7)) return 0;
    void *cls = api.object_get_class(str);
    if (!cls || !api.class_is_assignable_from(g_clsString, cls)) return 0;
    int len = *(int *)((char *)str + 0x10);
    if (len <= 0 || len > 128) return 0;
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
    void *s = *(void **)((char *)show + off_show_roleName);
    if (!qz_read_string(s, e->name, sizeof(e->name))) {
        s = *(void **)((char *)show + off_show_prefab);
        if (!qz_read_string(s, e->name, sizeof(e->name))) {
            s = *(void **)((char *)show + off_show_resBase);
            qz_read_string(s, e->name, sizeof(e->name));
        }
    }
    if (!e->name[0]) snprintf(e->name, sizeof(e->name), "Hero#%u", e->heroId);
}

static int qz_read_pos(void *show, QZVec3 *out) {
    QZVec3 p = *(QZVec3 *)((char *)show + off_show_pos);
    if (!isfinite(p.x) || !isfinite(p.y) || !isfinite(p.z) ||
        fabsf(p.x) > 1.0e7f || fabsf(p.y) > 1.0e7f || fabsf(p.z) > 1.0e7f ||
        (p.x == 0.0f && p.y == 0.0f && p.z == 0.0f)) {
        p = *(QZVec3 *)((char *)show + off_show_cachePos);
    }
    if (!isfinite(p.x) || !isfinite(p.y) || !isfinite(p.z) ||
        fabsf(p.x) > 1.0e7f || fabsf(p.z) > 1.0e7f) return 0;
    *out = p;
    return 1;
}

static int qz_read_show(void *show, int isMonster, QZEntity *e) {
    if (!qz_is_a(show, g_clsShowEntity)) return 0;
    if (*(uint8_t *)((char *)show + off_show_death)) return 0;

    memset(e, 0, sizeof(*e));
    e->isMonster = isMonster ? 1 : 0;
    if (isMonster) {
        e->isTeam = 0;
        e->isEnemy = 0;
    } else {
        int same = *(uint8_t *)((char *)show + off_show_sameCamp);
        e->isTeam = same ? 1 : 0;
        e->isEnemy = same ? 0 : 1;
    }
    e->guid = *(uint32_t *)((char *)show + off_show_guid);
    e->heroId = *(uint32_t *)((char *)show + off_show_id);
    e->hp = (float)*(int32_t *)((char *)show + off_show_hp);
    e->maxHp = (float)*(int32_t *)((char *)show + off_show_hpMax);
    if (!isfinite(e->hp)) e->hp = 0.0f;
    if (!(e->maxHp > 0.0f)) e->maxHp = 1.0f;

    QZVec3 root;
    if (!qz_read_pos(show, &root)) return 0;
    e->worldX = root.x;
    e->worldZ = root.z;

    QZVec3 head = root, foot = root, t;
    if (qz_invoke_vec3(show, g_mGetHead, NULL, &t)) head = t;
    else head.y += 180.0f;
    if (qz_invoke_vec3(show, g_mGetFoot, NULL, &t)) foot = t;
    if (fabsf(head.x) + fabsf(head.y) + fabsf(head.z) < 1.0f) { head = root; head.y += 180.0f; }
    if (fabsf(foot.x) + fabsf(foot.y) + fabsf(foot.z) < 1.0f) foot = root;
    e->headWorld = head;
    e->footWorld = foot;

    qz_copy_name(e, show);
    e->valid = 1;
    return 1;
}

static void qz_update_frame(void) {
    g_frame.count = 0;
    g_frame.inBattle = 0;
    if (!g_il2cpp_ready || !g_cfg.espEnabled) return;

    void *bm = qz_static_object(g_clsBattleManager, off_bm_instance);
    if (!bm) return;
    g_frame.inBattle = 1;
    if (!g_battle_logged) {
        g_battle_logged = 1;
        NSLog(@"[QZ] battle manager ready");
    }

    void *localShow = *(void **)((char *)bm + off_bm_localShow);
    if (!qz_is_a(localShow, g_clsShowEntity)) localShow = NULL;
    void *players = *(void **)((char *)bm + off_bm_showPlayers);
    void *monsters = *(void **)((char *)bm + off_bm_showMonsters);

    void **items = NULL;
    int n = 0;
    if (players && qz_list_items(players, &items, &n)) {
        if (!localShow) {
            for (int i = 0; i < n; i++) {
                void *s = items[i];
                if (!qz_is_a(s, g_clsShowEntity)) continue;
                if (*(uint8_t *)((char *)s + off_show_self)) { localShow = s; break; }
            }
        }
        for (int i = 0; i < n && g_frame.count < QZ_MAX_ENT; i++) {
            void *s = items[i];
            if (!s || s == localShow) continue;
            if (!qz_is_a(s, g_clsShowEntity)) continue;
            if (*(uint8_t *)((char *)s + off_show_self)) continue;
            int same = *(uint8_t *)((char *)s + off_show_sameCamp);
            if (same && !g_cfg.drawTeam) continue;
            QZEntity e;
            if (qz_read_show(s, 0, &e)) g_frame.ent[g_frame.count++] = e;
        }
    }

    if (localShow) {
        QZVec3 lp;
        if (qz_read_pos(localShow, &lp)) {
            g_frame.localX = lp.x;
            g_frame.localZ = lp.z;
        }
    }

    if (monsters && g_cfg.drawMonster && qz_list_items(monsters, &items, &n)) {
        for (int i = 0; i < n && g_frame.count < QZ_MAX_ENT; i++) {
            void *s = items[i];
            if (!s) continue;
            if (!qz_is_a(s, g_clsShowEntity)) continue;
            if (*(uint8_t *)((char *)s + off_show_death)) continue;
            QZEntity e;
            if (qz_read_show(s, 1, &e)) g_frame.ent[g_frame.count++] = e;
        }
    }

    // 距离（世界坐标，水平面）
    for (int i = 0; i < g_frame.count; i++) {
        QZEntity *e = &g_frame.ent[i];
        float dx = e->worldX - g_frame.localX;
        float dz = e->worldZ - g_frame.localZ;
        e->dist = sqrtf(dx * dx + dz * dz);
    }

    void *cam = qz_invoke_static_object(g_mCameraMain);
    if (!qz_is_a(cam, g_clsCamera)) cam = NULL;
    if (cam) {
        for (int i = 0; i < g_frame.count; i++) {
            QZEntity *e = &g_frame.ent[i];
            QZVec3 sh, sf;
            if (!qz_invoke_vec3(cam, g_mWorldToScreen, &e->headWorld, &sh)) continue;
            if (!qz_invoke_vec3(cam, g_mWorldToScreen, &e->footWorld, &sf)) continue;
            if (sh.z <= 0.01f || sf.z <= 0.01f) continue;
            e->topX = sh.x;
            e->topY = sh.y;
            e->botX = sf.x;
            e->botY = sf.y;
            e->onScreen = 1;
        }
    }
}

#pragma mark - 绘制与面板辅助

static UIColor *qz_accent(void) {
    return [UIColor colorWithRed:0.35 green:0.84 blue:1.0 alpha:1.0];
}

static void qz_toggle_config(int idx) {
    switch (idx) {
        case 0: g_cfg.espEnabled = !g_cfg.espEnabled; break;
        case 1: g_cfg.drawBox = !g_cfg.drawBox; break;
        case 2: g_cfg.drawHp = !g_cfg.drawHp; break;
        case 3: g_cfg.drawName = !g_cfg.drawName; break;
        case 4: g_cfg.drawDist = !g_cfg.drawDist; break;
        case 5: g_cfg.drawLine = !g_cfg.drawLine; break;
        case 6: g_cfg.drawMonster = !g_cfg.drawMonster; break;
        case 7: g_cfg.drawTeam = !g_cfg.drawTeam; break;
        case 8: g_cfg.drawRadar = !g_cfg.drawRadar; break;
        case 9: g_cfg.draw360 = !g_cfg.draw360; break;
        default: break;
    }
}

static NSString *qz_status_text(void) {
    if (!g_il2cpp_ready) return @"v4 · 等待 IL2CPP 初始化";
    if (!g_frame.inBattle) return @"v4 · IL2CPP 就绪 · 等待对局";
    return [NSString stringWithFormat:@"v4 · IL2CPP 就绪 · 实体 %d", g_frame.count];
}

static const CGFloat kQZPanelW = 336.0;
static const CGFloat kQZPanelH = 220.0;
static const CGFloat kQZPanelHeaderH = 64.0;
static const CGFloat kQZRowH = 26.0;
static const CGFloat kQZRowStep = 29.0;

static CGRect qz_row_rect_local(CGRect bounds, int col, int row) {
    CGFloat inner = bounds.size.width - 32.0;
    CGFloat colW = (inner - 12.0) * 0.5;
    CGFloat x = 16.0 + col * (colW + 12.0);
    CGFloat y = kQZPanelHeaderH + row * kQZRowStep;
    return CGRectMake(x, y, colW, kQZRowH);
}

static CGRect qz_close_rect_local(CGRect bounds) {
    return CGRectMake(bounds.size.width - 46.0, 6.0, 38.0, 38.0);
}

static void qz_draw_toggle(CGContextRef ctx, CGRect r, NSString *label, int on, UIColor *accent) {
    UIBezierPath *bg = [UIBezierPath bezierPathWithRoundedRect:r cornerRadius:8.0];
    [[UIColor colorWithWhite:1.0 alpha:0.055] setFill];
    [bg fill];
    [[UIColor colorWithWhite:1.0 alpha:0.14] setStroke];
    bg.lineWidth = 1.0;
    [bg stroke];

    NSDictionary *attrs = @{
        NSFontAttributeName: [UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium],
        NSForegroundColorAttributeName: [UIColor colorWithWhite:1.0 alpha:0.92]
    };
    [label drawAtPoint:CGPointMake(r.origin.x + 10.0, r.origin.y + 4.5) withAttributes:attrs];

    CGRect pr = CGRectMake(CGRectGetMaxX(r) - 40.0, r.origin.y + 6.5, 30.0, 13.0);
    UIBezierPath *pill = [UIBezierPath bezierPathWithRoundedRect:pr cornerRadius:6.5];
    [(on ? accent : [UIColor colorWithWhite:1.0 alpha:0.18]) setFill];
    [pill fill];
    CGFloat kx = on ? CGRectGetMaxX(pr) - 11.5 : pr.origin.x + 1.5;
    UIBezierPath *knob = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(kx, pr.origin.y + 1.5, 10.0, 10.0)];
    [[UIColor whiteColor] setFill];
    [knob fill];
}

static void qz_draw_esp(CGContextRef ctx, CGRect b) {
    if (!g_cfg.espEnabled || !g_frame.inBattle || g_frame.count <= 0) return;

    CGFloat scale = [UIScreen mainScreen].scale;
    if (scale <= 0.0) scale = 3.0;
    CGFloat W = b.size.width;
    CGFloat H = b.size.height;
    UIColor *accent = qz_accent();
    CGPoint from = CGPointMake(W * 0.5, H);

    for (int i = 0; i < g_frame.count; i++) {
        QZEntity *e = &g_frame.ent[i];
        if (!e->valid) continue;
        if (e->isTeam && !g_cfg.drawTeam) continue;
        if (e->isMonster && !g_cfg.drawMonster) continue;

        if (e->onScreen) {
            CGFloat tx = e->topX / scale;
            CGFloat ty = H - e->topY / scale;
            CGFloat bx = e->botX / scale;
            CGFloat by = H - e->botY / scale;
            if (tx > -120.0 && tx < W + 120.0 && ty > -120.0 && by < H + 120.0) {
                CGFloat h = by - ty;
                if (h < 8.0) h = 8.0;
                CGFloat w = h * 0.46f;
                CGRect box = CGRectMake((tx + bx) * 0.5 - w * 0.5, ty, w, h);
                UIColor *col = e->isEnemy ? accent
                              : (e->isMonster ? [UIColor colorWithRed:1.0 green:0.68 blue:0.25 alpha:1.0]
                                              : [UIColor colorWithRed:0.45 green:0.95 blue:0.75 alpha:1.0]);
                CGFloat alpha = e->isEnemy ? 1.0 : 0.72;
                [[col colorWithAlphaComponent:alpha] setStroke];

                if (g_cfg.drawBox) {
                    UIBezierPath *p = [UIBezierPath bezierPathWithRect:box];
                    p.lineWidth = 1.0;
                    [p stroke];
                    CGFloat c = 5.0;
                    UIBezierPath *corners = [UIBezierPath bezierPath];
                    [corners moveToPoint:CGPointMake(box.origin.x, box.origin.y + c)];
                    [corners addLineToPoint:CGPointMake(box.origin.x, box.origin.y)];
                    [corners addLineToPoint:CGPointMake(box.origin.x + c, box.origin.y)];
                    [corners moveToPoint:CGPointMake(CGRectGetMaxX(box) - c, box.origin.y)];
                    [corners addLineToPoint:CGPointMake(CGRectGetMaxX(box), box.origin.y)];
                    [corners addLineToPoint:CGPointMake(CGRectGetMaxX(box), box.origin.y + c)];
                    corners.lineWidth = 2.0;
                    [corners stroke];
                }
                if (g_cfg.drawLine) {
                    UIBezierPath *p = [UIBezierPath bezierPath];
                    [p moveToPoint:from];
                    [p addLineToPoint:CGPointMake(CGRectGetMidX(box), by)];
                    p.lineWidth = 0.8;
                    [[col colorWithAlphaComponent:0.55] setStroke];
                    [p stroke];
                }
                if (g_cfg.drawHp) {
                    CGFloat ratio = e->hp / (e->maxHp > 0.0f ? e->maxHp : 1.0f);
                    ratio = MAX(0.0, MIN(1.0, ratio));
                    CGRect hb = CGRectMake(box.origin.x - 5.0, box.origin.y, 3.0, box.size.height);
                    [[UIColor colorWithWhite:0.0 alpha:0.55] setFill];
                    [[UIBezierPath bezierPathWithRect:hb] fill];
                    CGRect fill = CGRectMake(hb.origin.x, CGRectGetMaxY(hb) - hb.size.height * ratio,
                                             hb.size.width, hb.size.height * ratio);
                    UIColor *hc = ratio > 0.5
                                  ? [UIColor colorWithRed:0.35 green:1.0 blue:0.55 alpha:1.0]
                                  : (ratio > 0.25
                                     ? [UIColor colorWithRed:1.0 green:0.78 blue:0.3 alpha:1.0]
                                     : [UIColor colorWithRed:1.0 green:0.35 blue:0.35 alpha:1.0]);
                    [hc setFill];
                    [[UIBezierPath bezierPathWithRect:fill] fill];
                }
                if (g_cfg.drawName) {
                    NSString *nm = [NSString stringWithUTF8String:e->name];
                    if (nm.length) {
                        NSDictionary *attrs = @{
                            NSFontAttributeName: [UIFont systemFontOfSize:10.5 weight:UIFontWeightSemibold],
                            NSForegroundColorAttributeName: col
                        };
                        CGSize sz = [nm sizeWithAttributes:attrs];
                        [nm drawAtPoint:CGPointMake(CGRectGetMidX(box) - sz.width * 0.5, ty - 15.0)
                         withAttributes:attrs];
                    }
                }
                if (g_cfg.drawDist) {
                    NSString *ds = [NSString stringWithFormat:@"%.0f", e->dist];
                    NSDictionary *attrs = @{
                        NSFontAttributeName: [UIFont systemFontOfSize:9.5 weight:UIFontWeightMedium],
                        NSForegroundColorAttributeName: [UIColor colorWithWhite:1.0 alpha:0.85]
                    };
                    CGSize sz = [ds sizeWithAttributes:attrs];
                    [ds drawAtPoint:CGPointMake(CGRectGetMidX(box) - sz.width * 0.5, by + 2.0)
                     withAttributes:attrs];
                }
            }
        }
    }

    // 雷达（右上角，基于世界坐标，不受屏幕投影影响）
    if (g_cfg.drawRadar) {
        CGFloat r = 44.0;
        CGPoint c = CGPointMake(W - r - 28.0, r + 30.0);
        [[UIColor colorWithWhite:0.0 alpha:0.30] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(c.x - r, c.y - r, r * 2, r * 2)] fill];
        [[UIColor colorWithWhite:1.0 alpha:0.35] setStroke];
        UIBezierPath *ring = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(c.x - r, c.y - r, r * 2, r * 2)];
        ring.lineWidth = 1.0;
        [ring stroke];
        UIBezierPath *cross = [UIBezierPath bezierPath];
        [cross moveToPoint:CGPointMake(c.x - r, c.y)];
        [cross addLineToPoint:CGPointMake(c.x + r, c.y)];
        [cross moveToPoint:CGPointMake(c.x, c.y - r)];
        [cross addLineToPoint:CGPointMake(c.x, c.y + r)];
        [[UIColor colorWithWhite:1.0 alpha:0.14] setStroke];
        cross.lineWidth = 0.7;
        [cross stroke];

        for (int i = 0; i < g_frame.count; i++) {
            QZEntity *e = &g_frame.ent[i];
            if (!e->valid || (!e->isEnemy && !e->isMonster)) continue;
            CGFloat dx = (e->worldX - g_frame.localX) / 1600.0f;
            CGFloat dz = (e->worldZ - g_frame.localZ) / 1600.0f;
            dx = MAX(-1.0, MIN(1.0, dx));
            dz = MAX(-1.0, MIN(1.0, dz));
            CGPoint p = CGPointMake(c.x + dx * r * 0.86, c.y + dz * r * 0.86);
            UIColor *mc = e->isMonster ? [UIColor orangeColor] : accent;
            [[mc colorWithAlphaComponent:0.95] setFill];
            [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(p.x - 2.5, p.y - 2.5, 5.0, 5.0)] fill];
        }
    }

    // 360° 指示（屏幕中心一圈三角标，按世界方位角指向敌人）
    if (g_cfg.draw360) {
        CGPoint c = CGPointMake(W * 0.5, H * 0.5);
        CGFloat r = 84.0;
        for (int i = 0; i < g_frame.count; i++) {
            QZEntity *e = &g_frame.ent[i];
            if (!e->valid || !e->isEnemy) continue;
            CGFloat dx = e->worldX - g_frame.localX;
            CGFloat dz = e->worldZ - g_frame.localZ;
            if (fabsf(dx) + fabsf(dz) < 1.0f) continue;
            CGFloat a = atan2f((float)dz, (float)dx);
            CGPoint p = CGPointMake(c.x + cosf(a) * r, c.y + sinf(a) * r);
            CGPoint p1 = CGPointMake(p.x + cosf(a) * 9.0, p.y + sinf(a) * 9.0);
            CGPoint p2 = CGPointMake(p.x + cosf(a + 2.5f) * 7.0, p.y + sinf(a + 2.5f) * 7.0);
            CGPoint p3 = CGPointMake(p.x + cosf(a - 2.5f) * 7.0, p.y + sinf(a - 2.5f) * 7.0);
            UIBezierPath *tri = [UIBezierPath bezierPath];
            [tri moveToPoint:p1];
            [tri addLineToPoint:p2];
            [tri addLineToPoint:p3];
            [tri closePath];
            [[accent colorWithAlphaComponent:0.9] setFill];
            [tri fill];
        }
    }
}

#pragma mark - 窗口与视图

static UIWindow *QZKeyWindow(void) {
    UIApplication *app = [UIApplication sharedApplication];
    if (!app) return nil;
    UIWindow *fallback = nil;
    for (UIWindow *w in app.windows) {
        if (!w.isKeyWindow) {
            if (!fallback && w.bounds.size.width > 0 && w.bounds.size.height > 0) fallback = w;
            continue;
        }
        if (w.bounds.size.width > 0 && w.bounds.size.height > 0) return w;
    }
    return fallback;
}

@interface QZOverlay : NSObject
+ (instancetype)shared;
- (void)markLaunched;
- (void)togglePanel;
- (void)watchLaunch;
@end

@interface QZPanelView : UIView
@end

@implementation QZPanelView

- (void)drawRect:(CGRect)rect {
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;
    CGContextClearRect(ctx, self.bounds);
    CGRect b = self.bounds;
    UIColor *accent = qz_accent();

    UIBezierPath *card = [UIBezierPath bezierPathWithRoundedRect:b cornerRadius:18.0];
    [[UIColor colorWithRed:0.035 green:0.055 blue:0.10 alpha:0.94] setFill];
    [card fill];
    [[UIColor colorWithWhite:1.0 alpha:0.22] setStroke];
    card.lineWidth = 1.0;
    [card stroke];

    NSDictionary *titleAttrs = @{
        NSFontAttributeName: [UIFont systemFontOfSize:20.0 weight:UIFontWeightHeavy],
        NSForegroundColorAttributeName: [UIColor whiteColor]
    };
    [@"轻舟内部" drawAtPoint:CGPointMake(18.0, 10.0) withAttributes:titleAttrs];

    NSDictionary *statusAttrs = @{
        NSFontAttributeName: [UIFont systemFontOfSize:11.0 weight:UIFontWeightMedium],
        NSForegroundColorAttributeName: accent
    };
    [qz_status_text() drawAtPoint:CGPointMake(18.0, 38.0) withAttributes:statusAttrs];

    NSDictionary *closeAttrs = @{
        NSFontAttributeName: [UIFont systemFontOfSize:24.0 weight:UIFontWeightLight],
        NSForegroundColorAttributeName: [UIColor colorWithWhite:1.0 alpha:0.8]
    };
    [@"×" drawAtPoint:CGPointMake(b.size.width - 38.0, 8.0) withAttributes:closeAttrs];

    NSString *labels[10] = {
        @"总开关", @"方框", @"血条", @"名称", @"距离",
        @"射线", @"野怪", @"队友", @"雷达", @"360° 指示"
    };
    const int vals[10] = {
        g_cfg.espEnabled, g_cfg.drawBox, g_cfg.drawHp, g_cfg.drawName, g_cfg.drawDist,
        g_cfg.drawLine, g_cfg.drawMonster, g_cfg.drawTeam, g_cfg.drawRadar, g_cfg.draw360
    };
    for (int i = 0; i < 10; i++) {
        int col = i / 5;
        int row = i % 5;
        qz_draw_toggle(ctx, qz_row_rect_local(b, col, row), labels[i], vals[i], accent);
    }
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    UITouch *t = touches.anyObject;
    if (!t) return;
    CGPoint p = [t locationInView:self];
    CGRect b = self.bounds;
    if (CGRectContainsPoint(qz_close_rect_local(b), p)) {
        [[QZOverlay shared] togglePanel];
        return;
    }
    for (int i = 0; i < 10; i++) {
        int col = i / 5;
        int row = i % 5;
        if (CGRectContainsPoint(qz_row_rect_local(b, col, row), p)) {
            qz_toggle_config(i);
            [self setNeedsDisplay];
            return;
        }
    }
}

@end

@interface QZESPView : UIView
@end

@implementation QZESPView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.userInteractionEnabled = NO;
        self.multipleTouchEnabled = NO;
        self.clearsContextBeforeDrawing = YES;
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

@implementation QZOverlay {
    UIWindow *_hostWindow;
    QZESPView *_espView;
    UIButton *_buttonView;
    QZPanelView *_panelView;
    CADisplayLink *_link;
    BOOL _installed;
    BOOL _launched;
    int _launchWatchTries;
    int _installTries;
    CFTimeInterval _loadTime;
    CFTimeInterval _launchTime;
    CFTimeInterval _lastInitTry;
}

+ (instancetype)shared {
    static QZOverlay *inst;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        inst = [[QZOverlay alloc] init];
        inst->_loadTime = CACurrentMediaTime();
    });
    return inst;
}

- (void)markLaunched {
    if (![NSThread isMainThread]) {
        __weak QZOverlay *ws = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [ws markLaunched]; });
        return;
    }
    if (_launched) return;
    _launched = YES;
    _launchTime = CACurrentMediaTime();
    NSLog(@"[QZ] didFinishLaunching");
    __weak QZOverlay *ws = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ [ws startInstallPolling]; });
}

- (void)watchLaunch {
    if (_launched) return;
    UIWindow *key = QZKeyWindow();
    if (key && key.bounds.size.width > 0 && key.bounds.size.height > 0 &&
        CACurrentMediaTime() - _loadTime >= 1.0) {
        // dylib 晚于启动通知加载时的兜底：keyWindow 已存在且距加载已过 1 秒。
        [self markLaunched];
        return;
    }
    if (++_launchWatchTries > 240) return;
    __weak QZOverlay *ws = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ [ws watchLaunch]; });
}

- (void)startInstallPolling {
    if (_installed) return;
    UIWindow *key = QZKeyWindow();
    if (key && key.bounds.size.width > 0 && key.bounds.size.height > 0) {
        [self installWithKeyWindow:key];
        return;
    }
    if (++_installTries > 240) {
        NSLog(@"[QZ] overlay install timed out waiting for key window");
        return;
    }
    __weak QZOverlay *ws = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ [ws startInstallPolling]; });
}

- (void)installWithKeyWindow:(UIWindow *)key {
    if (_installed) return;
    _installed = YES;
    _hostWindow = key;

    _espView = [[QZESPView alloc] initWithFrame:key.bounds];
    [key addSubview:_espView];

    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    [btn setTitle:@"轻舟" forState:UIControlStateNormal];
    [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightHeavy];
    btn.backgroundColor = [UIColor colorWithRed:0.05 green:0.10 blue:0.20 alpha:0.90];
    btn.layer.cornerRadius = 12.0;
    btn.layer.borderWidth = 1.0;
    btn.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.28].CGColor;
    [btn addTarget:self action:@selector(togglePanel) forControlEvents:UIControlEventTouchUpInside];
    _buttonView = btn;
    [key addSubview:_buttonView];

    _panelView = [[QZPanelView alloc] initWithFrame:CGRectZero];
    _panelView.backgroundColor = [UIColor clearColor];
    _panelView.opaque = NO;
    _panelView.hidden = YES;
    [key addSubview:_panelView];

    [self relayoutWithKey:key];

    _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick)];
    _link.preferredFramesPerSecond = 60;
    if (@available(iOS 15.0, *)) {
        _link.preferredFrameRateRange = CAFrameRateRangeMake(60.0, 60.0, 60.0);
    }
    [_link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];

    NSLog(@"[QZ] overlay installed (v4, keyWindow subviews)");
}

- (CGRect)buttonFrameForWindow:(UIWindow *)key {
    UIEdgeInsets in = key.safeAreaInsets;
    return CGRectMake(in.left + 8.0, in.top + 8.0, 78.0, 36.0);
}

- (CGRect)panelFrameForWindow:(UIWindow *)key {
    CGRect b = key.bounds;
    UIEdgeInsets in = key.safeAreaInsets;
    CGFloat w = MIN(kQZPanelW, b.size.width - 24.0);
    CGFloat h = MIN(kQZPanelH, b.size.height - 24.0);
    CGFloat x = round((b.size.width - w) * 0.5);
    CGFloat y = round((b.size.height - h) * 0.5);
    y = MAX(y, in.top + 8.0);
    if (y + h > b.size.height - 8.0) y = MAX(in.top + 8.0, b.size.height - h - 8.0);
    return CGRectMake(x, y, w, h);
}

- (void)relayoutWithKey:(UIWindow *)key {
    if (!_installed || !key) return;
    _espView.frame = key.bounds;
    _buttonView.frame = [self buttonFrameForWindow:key];
    _panelView.frame = [self panelFrameForWindow:key];
    [_espView setNeedsDisplay];
    [_panelView setNeedsDisplay];
}

- (void)attachToWindow:(UIWindow *)key {
    if (!_installed || !key) return;
    if (_espView.superview != key) {
        [_espView removeFromSuperview];
        [_buttonView removeFromSuperview];
        [_panelView removeFromSuperview];
        [key addSubview:_espView];
        [key addSubview:_buttonView];
        [key addSubview:_panelView];
    }
    _hostWindow = key;
    [self relayoutWithKey:key];
}

- (void)togglePanel {
    UIWindow *key = QZKeyWindow();
    if (!key || !_panelView) return;
    if (key != _hostWindow || _espView.superview != key) [self attachToWindow:key];
    else [self relayoutWithKey:key];
    _panelView.hidden = !_panelView.hidden;
    if (!_panelView.hidden) {
        [_panelView setNeedsDisplay];
        [key bringSubviewToFront:_panelView];
    }
}

- (void)tick {
    if (!_installed) return;
    UIWindow *key = QZKeyWindow();
    if (!key) return;

    if (key != _hostWindow || _espView.superview != key) [self attachToWindow:key];
    if (!CGRectEqualToRect(_espView.frame, key.bounds)) [self relayoutWithKey:key];

    // 游戏新加 subview 到我们上面时，把三层重新抬回最上（顺序：绘制层 < 按钮 < 面板）。
    if (key.subviews.lastObject != _panelView) {
        [key bringSubviewToFront:_espView];
        [key bringSubviewToFront:_buttonView];
        [key bringSubviewToFront:_panelView];
    }

    if (!g_il2cpp_ready) {
        CFTimeInterval now = CACurrentMediaTime();
        if (_launched && now - _launchTime >= 1.0 && now - _lastInitTry >= 0.5) {
            _lastInitTry = now;
            qz_try_il2cpp_init();
        }
    }

    if (g_il2cpp_ready) {
        qz_update_frame();
        [_espView setNeedsDisplay];
    }
    if (!_panelView.hidden) [_panelView setNeedsDisplay];
}

@end

__attribute__((constructor))
static void qz_ctor(void) {
    // dyld 加载期：只投递到主队列并注册启动通知；不碰 IL2CPP、不 dlsym、不建后台线程。
    dispatch_async(dispatch_get_main_queue(), ^{
        NSLog(@"[QZ] libqingzhou loaded (safe build v4)");
        [[NSNotificationCenter defaultCenter]
            addObserverForName:UIApplicationDidFinishLaunchingNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
                        [[QZOverlay shared] markLaunched];
                    }];
        [[QZOverlay shared] watchLaunch];
    });
}
