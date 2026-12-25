import Foundation
import Darwin
import UIKit

struct InstalledApp: Identifiable, Hashable {
    let id: String
    var name: String
    var version: String
    var isSystem: Bool
}

enum InstalledAppsProvider {
    private static let frameworksLoaded: Bool = {
        _ = dlopen("/System/Library/PrivateFrameworks/MobileCoreServices.framework/MobileCoreServices", RTLD_LAZY)
        _ = dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_LAZY)
        _ = dlopen("/System/Library/PrivateFrameworks/LaunchServices.framework/LaunchServices", RTLD_LAZY)
        return true
    }()

    private(set) static var diagnostics: [String] = []

    static func load() -> [InstalledApp] {
        var lines: [String] = []
        _ = frameworksLoaded
        let hasClass = NSClassFromString("LSApplicationWorkspace") != nil
        lines.append("LSApplicationWorkspace 类：\(hasClass ? "已加载" : "未找到")")

        var result = viaWorkspace("allInstalledApplications", log: &lines)
        if result.isEmpty { result = viaWorkspace("allApplications", log: &lines) }
        if result.isEmpty { result = viaEnumerate(log: &lines) }
        if result.isEmpty { result = viaMobileInstallation(log: &lines) }
        if result.isEmpty { result = probeKnownApps(log: &lines) }
        diagnostics = lines
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func workspace() -> NSObject? {
        guard let cls = NSClassFromString("LSApplicationWorkspace") as? NSObject.Type else { return nil }
        guard let ws = cls.perform(NSSelectorFromString("defaultWorkspace"))?.takeUnretainedValue() as? NSObject
        else { return nil }
        return ws
    }

    private static func viaWorkspace(_ selector: String, log: inout [String]) -> [InstalledApp] {
        guard let ws = workspace() else {
            log.append("\(selector)：workspace 为空")
            return []
        }
        guard let any = ws.perform(NSSelectorFromString(selector))?.takeUnretainedValue() as? [NSObject] else {
            log.append("\(selector)：返回空或不可访问")
            return []
        }
        let apps = any.compactMap { app(from: $0) }
        log.append("\(selector)：\(apps.count) 个")
        return apps
    }

    private static func viaEnumerate(log: inout [String]) -> [InstalledApp] {
        guard let ws = workspace() else { return [] }
        let sel = NSSelectorFromString("enumerateApplicationsOfType:block:")
        guard ws.responds(to: sel), let imp = ws.method(for: sel) else {
            log.append("enumerateApplicationsOfType：方法不存在")
            return []
        }
        typealias EnumFn = @convention(c) (AnyObject, Selector, UInt, @convention(block) (AnyObject) -> Void) -> Void
        let fn = unsafeBitCast(imp, to: EnumFn.self)
        var out: [InstalledApp] = []
        for type in [UInt(0), UInt(1), UInt(2)] {
            fn(ws, sel, type) { proxy in
                if let a = app(from: proxy as AnyObject) { out.append(a) }
            }
        }
        var seen = Set<String>()
        let unique = out.filter { seen.insert($0.id).inserted }
        log.append("enumerateApplicationsOfType：\(unique.count) 个")
        return unique
    }

    private static func viaMobileInstallation(log: inout [String]) -> [InstalledApp] {
        guard let h = dlopen("/System/Library/PrivateFrameworks/MobileInstallation.framework/MobileInstallation", RTLD_LAZY),
              let sym = dlsym(h, "MobileInstallationLookup") else {
            log.append("MobileInstallationLookup：符号不可用")
            return []
        }
        typealias Lookup = @convention(c) (CFDictionary?, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<CFDictionary>?
        let fn = unsafeBitCast(sym, to: Lookup.self)
        var err: Unmanaged<CFError>?
        guard let res = fn(nil, &err)?.takeRetainedValue() as? [String: Any] else {
            log.append("MobileInstallationLookup：被拒绝")
            return []
        }
        var out: [InstalledApp] = []
        for (bid, value) in res {
            guard let info = value as? [String: Any] else { continue }
            let name = info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? bid
            let ver = info["CFBundleShortVersionString"] as? String ?? "-"
            let type = info["ApplicationType"] as? String ?? ""
            out.append(InstalledApp(id: bid, name: name, version: ver, isSystem: type == "System"))
        }
        log.append("MobileInstallationLookup：\(out.count) 个")
        return out
    }

    // 私密 API 全部被拦截时的兜底：用 URL Scheme 探测常见 App
    private struct KnownApp {
        let bundle: String; let name: String; let scheme: String
    }
    private static let knownApps: [KnownApp] = [
        .init(bundle: "com.tencent.xin", name: "微信", scheme: "weixin://"),
        .init(bundle: "com.tencent.mqq", name: "QQ", scheme: "mqq://"),
        .init(bundle: "com.ss.iphone.ugc.Aweme", name: "抖音", scheme: "snssdk1128://"),
        .init(bundle: "com.xingin.xhs", name: "小红书", scheme: "xhsdiscover://"),
        .init(bundle: "com.sina.weibo", name: "微博", scheme: "sinaweibo://"),
        .init(bundle: "tv.danmaku.bili", name: "哔哩哔哩", scheme: "bilibili://"),
        .init(bundle: "com.alipay.iphoneclient", name: "支付宝", scheme: "alipay://"),
        .init(bundle: "com.taobao.taobao", name: "淘宝", scheme: "taobao://"),
        .init(bundle: "com.tencent.live4iphone", name: "腾讯视频", scheme: "tenvideo://"),
        .init(bundle: "com.netease.cloudmusic", name: "网易云音乐", scheme: "orpheus://"),
        .init(bundle: "org.telegram.Telegram-iOS", name: "Telegram", scheme: "tg://"),
        .init(bundle: "net.whatsapp.WhatsApp", name: "WhatsApp", scheme: "whatsapp://"),
        .init(bundle: "com.burbn.instagram", name: "Instagram", scheme: "instagram://"),
        .init(bundle: "com.google.ios.youtube", name: "YouTube", scheme: "youtube://"),
        .init(bundle: "com.spotify.client", name: "Spotify", scheme: "spotify://"),
        .init(bundle: "com.atebits.Tweetie2", name: "X", scheme: "twitter://")
    ]

    private static func probeKnownApps(log: inout [String]) -> [InstalledApp] {
        var found: [InstalledApp] = []
        for item in knownApps {
            if let u = URL(string: item.scheme), UIApplication.shared.canOpenURL(u) {
                found.append(InstalledApp(id: item.bundle, name: item.name, version: "未知", isSystem: false))
            }
        }
        log.append("URL Scheme 探测：\(found.count) 个")
        return found
    }

    private static func app(from proxy: AnyObject) -> InstalledApp? {
        guard let obj = proxy as? NSObject else { return nil }
        func str(_ sel: String) -> String? {
            guard obj.responds(to: NSSelectorFromString(sel)) else { return nil }
            return obj.perform(NSSelectorFromString(sel))?.takeUnretainedValue() as? String
        }
        guard let bid = str("bundleIdentifier") else { return nil }
        let type = str("applicationType") ?? ""
        return InstalledApp(id: bid,
                            name: str("localizedDisplayName") ?? str("itemName") ?? bid,
                            version: str("shortVersionString") ?? str("bundleVersion") ?? "-",
                            isSystem: type == "System")
    }
}
