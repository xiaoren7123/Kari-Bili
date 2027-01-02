//
//
//  KariBiliApp.swift
//  KariBili
//
//  Created by memz233 on 2024/2/10.
//
//===----------------------------------------------------------------------===//
//
// This source file is part of the KariBili open source project
//
//  Copyright (c) 2024 Darock Studio and the KariBili project authors
// Licensed under GNU General Public License v3
//
// See https://darock.top/LICENSE.txt for license information
//
//===----------------------------------------------------------------------===//

import Darwin
import SwiftUI
import DarockUI
import SwiftyJSON
import SDWebImage
import DarockFoundation
import SDWebImagePDFCoder
import SDWebImageSVGCoder
import SDWebImageWebPCoder
#if os(watchOS)
import WatchKit
#else
import CoreHaptics
#endif

//!!!: Debug Setting, Set false Before Release
var debug = false
var debugBuild: Bool {
    #if DEBUG
    true
    #else
    false
    #endif
}

var isShowMemoryInScreen = false

var isInOfflineMode = false

#if os(watchOS)
var isInLowBatteryMode = false
#endif

// BUVID
var globalBuvid3 = UserDefaults.standard.string(forKey: "GlobalBuvid3") ?? ""
var globalBuvid4 = UserDefaults.standard.string(forKey: "GlobalBuvid4") ?? ""

/// buvid3 的稳定兜底值：globalBuvid3 拿不到时也不能每次请求现生成，
/// 否则每个请求都是"新设备"，B 站风控会直接拦掉（-352 / -799）。
var fallbackBuvid3: String {
    if !globalBuvid3.isEmpty {
        return globalBuvid3
    }
    if let saved = UserDefaults.standard.string(forKey: "FallbackBuvid3"), !saved.isEmpty {
        return saved
    }
    let generated = UuidInfoc.gen()
    UserDefaults.standard.set(generated, forKey: "FallbackBuvid3")
    return generated
}

// swiftlint:disable no_c_style_comment
/*
 ::::::::::::::-:=**=========+===++++++++++*%+*%%%%#%%%%%*++#@%%%@@@%%@@@%%%%%%%*+*#****#%%@@@@@@@@@%
 ::::::::::::::::===========+===++++++++++#@*+%%%%%%%%%%@%*++#@%%@@@@%%@@%%%%%%@%*+********#%@@@@@@@%
 :::::::::::::::::-========+==+++++=++++*%@#+%%%%%#%%%%%%%@%*+#@%%%%%@%%@%%%%%%%@%++***##%@@@@@@@@%%*
 ::::::::::::::::=========+==+++====+++*%%%+#%%%%#%%%%%%%%%@%*+%@%%%%%@%%@%%%%%%%%*+**#@@@@@@@@@@@@#:
 :::::::::::::::============++=====+++#%%%#*@%%%##@%%%%%%%%%%@*+%%%%%%%@%%@%%%%%%@*+***%@@@@@@@@@@#:-
 ::::::::::::::============++=====+++#%%%%*%%%%%#%%#%%%%%%%%%%@**@%@%%%%@%%%%%%%%@#****#%%@@@@@@@@%*-
 :::::::::::::============++======++*%%#%%#%%%%#%%%#@%%%%%%%%%%@*%@%%@%%%%%%%%%%%%%%#+*#%@@@@@@@%%*=-
 ::::::::::::=-==========++===+==++*%%##%%%%%%%%%%*%%%%%%%%%%#%%%####%@%%%%%%%%%%%%@%+***#%@@@@*--::-
 :::::::::::=-===========+======+++%%%*%%%%%%%%%@*+%%%%%%%%%%%%%%%**%#%@%%%%%%%%%%%%%*+*****#%@#-----
 ::::::::::=:-==========+======+++*%%#*%%%%%%#%%*+*%%%%%%%%%%%#%%%#++%#%@%%%%%%%%%%%%*****#++*##=----
 :::::::::=::==================+++#%%*#%%%%%%%@#+*+%%%%%%%%%%%%%%%%%++%#%@%%%%%%%%%%%#@%#%@%+%@%=:---
 ::::::::--:=========+==+====+=+++%%%*%%%%%%%%***#+#%%%%%%%%%%%#%%%%%*+#%#@%%%%%%%%%%#%%@%%@*%%@*-::-
 :::::::--:-=========+========+++*%%##%%%#%@%+*%*#**%%%%%%%%%%%#%%%%%%#+#%#%%%%%%%%%%#%%%%%@##@%%#*=:
 ::::::--::=========+=-+====+====*%%#*%%#%%*+*%####+%%%%%%#%%%%##%%%%#@#+#%#%@%%%###%%%%%%%@%#@%@*-**
 ::::::-::-=========+======+*+=++*%%**#%%#++#@##%#%+*@%%%%%%%%%%#%%%%*%@%+*%#%%##%%%%%%@%%%%@#%@%%-:=
 :::::-:::==========+======##+=+++%%###*+=*%%%##%%%%+%%%%%##%%*#*%%%@#*@%%+#%%#%%%@%%%%@%%%%@%%@%##-:
 ::::-:::-==========+-==+=***#++++###*=+*#%%%%%#%@%@#+%%%%#%%%*#**%%%%+#%%%##%#%@%%%%%%@%%%@%%%%@*%#-
 ::::::::===========+----::..:::-=+###*%%%%%%%@##%@%@#*@%%#%%#%#%*#%%%+#%**+**%#%%%%%%%@%%%@%%%%%%+%%
 ::::::::=========+++=-- :==+-.::::=*@#%%%%#%%@%##@@%@##@%%%#%@#@%*%%*#***%*#%*%#%%%%%#@%%%%%%%%%%*+%
 :::::::-=========*#+==#-=@@@=-===--+#%#%%%##%@@@##@@@@%##%##%##@@%#%%+=*@@*#@#+##%@%%#%%#%%%@%%@%#++
 :::::::-========+%%+==##+%@@---=--+#*#%##%%*%@@@@%#%@@@#*+=-----======++%@*#%%#+##%%%#%%*%%%%%%%%%#=
 :::::::=========#%%#=-*%%%@@==*+-=+-*@%@##%%%@@@@@@%%@%**#-:-----::-.:--+%*%%%@#*##%%#%#*@%%%%%%%%@#
 :::::::=======++#%%%+=+#%@%@%*%%###+%@@@@%%%#%@@@@@@@@%@@%-==+*==*%@%*:.-#*%%%%%%%%%%#%+*@%%%%%%%%%%
 .-::::-========+%%%%+++#%@@@@%#%%%#%@@@@@@@@%%%@@@@@@@@@@*-==##===+@@%+*##*%%%%%%%%%%%++#%%%%%%%%%%%
 .--::--====-===+#%%%*#=*#%@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@%+#####+-#@%%%%#+#%%%%%%%%%%%++#%%%%%%%#%%%
 .--:----========*@%%##*+*%@@@%@@@@@@@@@@@@@@@@@@@@@@@@@@@@##%%%#*#@@@@%##+%%%%%%%%%%%%*+%%%%%#%@#*%%
 .-=:-=--==-=-==++%%%#**#*#%@@@@@@@@@@@@@@%%%@@@@@@@@@@@@@@@@@@@%@@@@@%#%**@%%%%%%%%%%%#+%%%%%#%%#+#%
 ::=-=--===-======+%%%%==+#%@@@@@@@@@@@@@@%%%@@@@@@@@@@@@@@@@@@@@@@@@@%##=%%%%%%%%%%%%%%*%%%%**%%*=*%
 -===-====--=====+=*%%%*=-*#%@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@##**%%%%%%%%%%%#%%%%%%%+#%%*:+#
 -=======--:======+=*%%=+==##%@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@%###%%%%%%%%%%%%*#%%%%%#+%%%+:-*
 =======-:::=========*%*-==+##%@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@#*#*#%%%%%%%%%%%%+*%#%%%+*%%#-:-=
 ======---==-=========+%+-==+*#%@@@@@@@@@@@%%%%@@@@@@@@@@@@@@@@@@@%+-=++%%#%%%%%%%%%*+*%%#%*=#%%*-:-=
 =====--====-===========#+====++#%@@@@@@@@@%%%%@@@@@@@@@@@@@@@@@%*--+==#%#%%%%%%%%%#+++%%##%#%%*=:-==
 ===-:-====---===========+++===+++*%@@@@@@@@@@@@@@@@@@@@@@@@@%*=:::+==+%#*%%%%%%%%%+*++%%%#%%%*+--=+=
 ==-::===-:----=========+=-+-::-=+++=*%@@@@@@@@@@@@@@@@@%%#+==-==+**++%%+#%%%%%%%%#+*++%%%%#%*+-:-==+
 =-:::==-..-----=========#+-::-++=++: :*#%@@@@@@@@%%%###****#%%%%%#+=#%++%%%%%%%%%=*+++%%#%#++=:--=+%
 -::::=-:-------=========+#-::+%#*==:.:-+++*##########%%%%%%##*++=-:+%+=*%%%%%%%%*-*+++%%*#%#-::::-==
 -----=--------++=========+#--*##%#+:--:*+++**##%%%%##**+==---------%*-=#%%%%%%%#++==++%%++#%*:::::::
 --------------++++========+*=+%###%*--+*#%%%%##*++=------==+**##+=*#*+=#%%%%%%%+*+=+=*%#+++#@#=:::::
 ------:-------++++==========*+#####%#+*%##*+=-----=++*###%%%%%%#==###+=*%##%%%#+*+++=*%*+++==#%*=:::
 ----::...:---:=++++*++=:-====++*######+=----=+**##%%%%%########*=+*##*++%##%%%*+++++-%#=+++::-+**+++
 --:....::..-:::=++#%#+:::======++######+-+*#%##################*=+####++*%*%%#+++++=*#++++=+++==+###
 :.....-+=..-::.-++#*=:-+#***++-::-+***###++**###################=+#####++*##%#+++==+*++++++==+*#%###
 .....:++- -=::.:-+=::=*########*-:-*######+==++**###############*=%#####+=++%#++=++=+=+====+#%%#####
 ..:..+++..+-.:.::::-+############=::=*#####*+++++++*############%**%%#%%%#+=+%++++=====-=*#%######%%
  :+::++: -+---:::::###############*=::=*######***#*#**#***********+=***++=-::=*===+++++*########%#*+
 :+*-=+=.:---::.::::=################*=::-+*#####*=-:-:::::----------------=-::+++++++**######%#*+-::
 ++--++=-:::::.::::::=+*###############*+=--==+=-:::-+:--====================-:=+++++**+#**#%#+-:::::
 ++:+++=:.:::..:::::-*==+**###############*+=:::---+%--=======================--+++++#++++**+-:::::::
 +++++=::::..--:::::-##*++=++***##***++=+*===+*****%=-=========================-++++**++**+--------::
 
 
 
 
 Xcode哥😭，求你了🙏别把fatal往main抛，闭包，精确到闭包就行求你了🙏我在也不跑了哥，我真的太痒了，求你了，我听话，我以后再也不闹了🤐，求你了哥，给我定位到闭包吧，我现在身体痒的要死😫，求求你了🙏，哥，你就最后再给我一次吧我求求你了🙏哥，你要什么我都给你，你再给我一集🤌就好，我现在身体里像是有蚂蚁在爬😫，太痒了 哥，给我一集吧，最后一次，我发誓✋，真的是最后一次了
   |  main
   |
  \/
*/
// swiftlint:enable no_c_style_comment
@main
struct DarockBiliApp: App {
    #if os(watchOS)
    @WKApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    #else
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    #endif
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    // Screen Time
    @AppStorage("isSleepNotificationOn") private var isSleepNotificationOn = false
    @AppStorage("notifyHour") private var notifyHour = 0
    @AppStorage("notifyMinute") private var notifyMinute = 0
    @AppStorage("IsScreenTimeEnabled") private var isScreenTimeEnabled = true
    @AppStorage("BlurWhenScreenSleep") private var blurWhenScreenSleep = false
    @AppStorage("IsReduceBrightness") private var isReduceBrightness = false
    @AppStorage("ReduceBrightnessPercent") private var reduceBrightnessPercent = 0.1
    @State private var screenTimeCaculateTimer: Timer?
    @State private var isLowBatteryMode = false
    #if os(watchOS)
    @State private var brightnessPollTimer: Timer?
    @State private var inactiveSince: Date?
    @State private var isAppActive = true
    @State private var inactiveLongEnough = false
    #endif
    // Debug Controls
    @State private var isShowingDebugControls = false
    @State private var systemResourceRefreshTimer: Timer?
    @State private var memoryUsage: Float = 0.0
    @State private var isShowMemoryUsage = false
    @State private var currentHour = 0
    @State private var currentMinute = 0
    // Handoff
    @State private var handoffVideoDetails = [String: String]()
    @State private var shouldPushVideoView = false
    // FileLocker
    @State private var fileLockerPwd = UserDefaults.standard.string(forKey: "FileLockerPassword") ?? ""
    @State private var fileLockerRecoverCode = UserDefaults.standard.string(forKey: "FileLockerRecoverCode") ?? ""
    @State private var fileLockerRetryCount = 0
    @State private var fileLockerInput = ""
    @State private var recoveryCodeInput = ""
    // Navigators
    @State private var urlOpenVideoDetails: [String: String]?
    private var shouldHideContent: Bool {
        #if os(watchOS)
        // watchOS 没有公开的屏幕亮度接口，只能用 always-on 降低亮度与进入后台这两个信号
        return isLuminanceReduced || scenePhase == .background
        #else
        return isLuminanceReduced || scenePhase != .active
        #endif
    }

    var body: some SwiftUI.Scene {
        WindowGroup {
            if fileLockerPwd != "" {
                NavigationStack {
                    List {
                        Section {
                            Text(fileLockerRetryCount == 0 ? "文件保险箱已启用" : "输入错误")
                                .font(.title3)
                                .bold()
                                .listRowBackground(Color.clear)
                        }
                        Section {
                            TextField("密码", text: $fileLockerInput) {
                                if fileLockerInput == fileLockerPwd {
                                    fileLockerPwd = ""
                                } else {
                                    fileLockerInput = ""
                                    fileLockerRetryCount++
                                }
                            }
                            .submitLabel(.continue)
                        }
                        if fileLockerRetryCount >= 3 {
                            Section {
                                TextField("使用恢复密钥", text: $recoveryCodeInput) {
                                    if recoveryCodeInput == fileLockerRecoverCode {
                                        fileLockerPwd = ""
                                    } else {
                                        recoveryCodeInput = ""
                                        fileLockerRetryCount++
                                    }
                                }
                                .submitLabel(.continue)
                            }
                        }
                    }
                }
            } else {
                ZStack {
                    // 分页不再各自包 NavigationStack，push 统一走这一层：
                    // 二级页整屏覆盖，TabView 的横划翻页在二级页里自然失效；
                    // 标题由 ContentView 的 watchTabTitle 统一给，各页 toolbar 按选中分页显隐
                    NavigationStack {
                        ContentView()
                            .navigationDestination(item: $urlOpenVideoDetails) { detail in
                                VideoDetailView(videoDetails: detail)
                            }
                    }
                    TipOverlayView()
                        .zIndex(9999)
                }
                // 控制中心 / 通知中心时屏幕仍是正常亮度，靠亮度而不是 scenePhase 判断人是否在看
                .blur(radius: (blurWhenScreenSleep && shouldHideContent) ? 20 : 0)
                .animation(.easeInOut(duration: 0.2), value: isLuminanceReduced)
                // scenePhase 变化（控制中心、切后台）不再驱动整棵树的动画重排：
                // 重排会让 NavigationStack 先画一帧根页，看起来像"回到一级菜单再加载二级"
                .privacySensitive(blurWhenScreenSleep)
                .onAppear {
                    #if os(watchOS)
                    isInLowBatteryMode = UserDefaults.standard.bool(forKey: "IsInLowBatteryMode")
                    if brightnessPollTimer == nil {
                        // 轮询屏幕亮度：垂手腕/熄屏会明显变暗，控制中心则是正常亮度
                        brightnessPollTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
                            guard blurWhenScreenSleep else {
                                if inactiveLongEnough {
                                    inactiveLongEnough = false
                                }
                                inactiveSince = nil
                                return
                            }
                            if isAppActive {
                                inactiveSince = nil
                                if inactiveLongEnough {
                                    inactiveLongEnough = false
                                }
                            } else {
                                if inactiveSince == nil {
                                    inactiveSince = Date()
                                }
                                if let since = inactiveSince {
                                    let longEnough = Date().timeIntervalSince(since) >= 1.0
                                    if longEnough != inactiveLongEnough {
                                        inactiveLongEnough = longEnough
                                    }
                                }
                            }
                        }
                    }
                    #endif
                    
                    Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
                        UserDefaults.standard.set(isLowBatteryMode, forKey: "IsInLowBatteryMode")
                    }
                    
                    Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { timer in
                        if isShowMemoryInScreen {
                            isShowMemoryUsage = true
                            Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
                                memoryUsage = getMemory()
                            }
                            timer.invalidate()
                        }
                    }
                    let timer = Timer(timeInterval: 1, repeats: true) { _ in
                        currentHour = getCurrentTime().hour
                        currentMinute = getCurrentTime().minute
                    }
                    let sleepTimeCheck = Timer(timeInterval: 60, repeats: true) { _ in
                        if currentHour == notifyHour && currentMinute == notifyMinute && isSleepNotificationOn {
                            tipWithText(String(localized: "Sleep.notification"), symbol: "bed.double.fill")
                        }
                    }
                    RunLoop.current.add(timer, forMode: .default)
                    timer.fire()
                    RunLoop.current.add(sleepTimeCheck, forMode: .default)
                    sleepTimeCheck.fire()
                }
                .overlay {
                    VStack {
                        HStack {
                            if isLowBatteryMode {
                                Image(systemName: "circle")
                                    .font(.system(size: 17, weight: .heavy))
                                    .foregroundColor(.accentColor)
                                    .offset(y: 10)
                            }
                        }
                        Spacer()
                    }
                    .ignoresSafeArea()
                    if isShowMemoryUsage {
                        VStack {
                            HStack {
                                Spacer()
                                Text("Memory.indicator.\(String(format: "%.2f", memoryUsage))")
                                    .font(.system(size: 10, weight: .medium))
                                    .offset(y: 26)
                            }
                            Spacer()
                        }
                        .ignoresSafeArea()
                    }
                    if debug {
                        HStack {
                            VStack {
                                Button(action: {
                                    isShowingDebugControls.toggle()
                                }, label: {
                                    Text(isShowingDebugControls ? "Close Debug Controls" : "Show Debug Controls")
                                        .font(.system(size: 12))
                                        .foregroundColor(.blue)
                                })
                                .buttonStyle(.plain)
                                .offset(x: 15, y: 5)
                                if isShowingDebugControls {
                                    VStack {
                                        HStack {
                                            Text("Memory Usage: \(memoryUsage) MB")
                                            Spacer()
                                        }
                                        .allowsHitTesting(false)
                                    }
                                    .font(.system(size: 10))
                                    .onAppear {
                                        Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { timer in
                                            systemResourceRefreshTimer = timer
                                            memoryUsage = getMemory()
                                        }
                                    }
                                    .onDisappear {
                                        systemResourceRefreshTimer?.invalidate()
                                    }
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 3)
                            .padding(.vertical, 1)
                            Spacer()
                        }
                        .ignoresSafeArea()
                    }
                }
                .onContinueUserActivity("com.darock.DarockBili.video-play") { activity in
                    if let videoDetails = activity.userInfo as? [String: String] {
                        handoffVideoDetails = videoDetails
                        shouldPushVideoView = true
                    }
                }
                #if os(iOS)
                .onOpenURL { url in
                    let dec = url.absoluteString.urlDecoded()
                    let spd = dec.split(separator: "/").dropFirst()
                    switch spd[1] {
                    case "withvideodetail":
                        let kvs = dec.split(separator: "/", maxSplits: 2)[2].split(separator: "&") // e.g.: ["BV=xxx", "Title=xxx"]
                        var details = [String: String]()
                        for kv in kvs {
                            let kav = kv.split(separator: "=")
                            details.updateValue(String(kav[1]), forKey: String(kav[0]))
                        }
                        urlOpenVideoDetails = details
                    case "openbvid":
                        let bvid = spd[2]
                        urlOpenVideoDetails = ["Pic": "", "Title": "Loading...", "BV": String(bvid), "UP": "Loading...", "View": "1", "Danmaku": "1"]
                    default:
                        break
                    }
                }
                #endif
            }
        }
        .onChange(of: scenePhase) {
            switch scenePhase {
            case .background:
                #if os(watchOS)
                isAppActive = false
                // 记下离开的时刻：被系统停掉重建时据此判断该不该恢复上一页
                UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: "LastMainTabSelectionAt")
                #endif
            case .inactive:
                #if os(watchOS)
                isAppActive = false
                UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: "LastMainTabSelectionAt")
                #endif
            case .active:
                #if os(watchOS)
                isAppActive = true
                #endif
                SDImageCodersManager.shared.addCoder(SDImageWebPCoder.shared)
                SDImageCodersManager.shared.addCoder(SDImageSVGCoder.shared)
                SDImageCodersManager.shared.addCoder(SDImagePDFCoder.shared)
                // resumeStableImageCache：调出/关闭控制中心、切后台回来都会走 .active，
                // 以前每次都关掉内存缓存再 clearMemory()，封面全被踢出内存逐张重新解码，
                // 整屏先灰一下再亮起来，看着就是"重新加载"。这里保持内存缓存开启，
                // 回前台直接复用缩略图；只保留弱引用缓存，内存吃紧时由系统回收
                SDImageCache.shared.config.shouldCacheImagesInMemory = true
                SDImageCache.shared.config.shouldUseWeakMemoryCache = true
                
                updateBuvid()
                
                #if os(watchOS)
                WKInterfaceDevice.current().isBatteryMonitoringEnabled = true
                #else
                initHapticEngine()
                #endif
                
                if isScreenTimeEnabled {
                    if screenTimeCaculateTimer == nil {
                        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { timer in
                            screenTimeCaculateTimer = timer
                            let df = DateFormatter()
                            df.dateFormat = "yyyy-MM-dd"
                            let dateStr = df.string(from: Date.now)
                            UserDefaults.standard.set(UserDefaults.standard.integer(forKey: "ScreenTime\(dateStr)") + 1, forKey: "ScreenTime\(dateStr)")
                        }
                    }
                }
                
                UserDefaults(suiteName: "group.darockst")?.set(true, forKey: "DCIsKariBiliInstalled")
                
            @unknown default:
                break
            }
        }
    }
}

#if !os(watchOS)
class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { isGrand, _ in
            DispatchQueue.main.async {
                if isGrand {
                    UIApplication.shared.registerForRemoteNotifications()
                }
            }
        }
        
        kariRequestAPI("/analyze/add/MLStatsiOSAppStartupCount") { _, _ in }
        
        return true
    }
    
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let tokenString = deviceToken.hexEncodedString()
        UserDefaults.standard.set(tokenString, forKey: "UserNotificationToken")
        if !UserDefaults.standard.bool(forKey: "IsNotificationRegistered") {
            kariRequestAPI("/apns/devtoken/add/KariBili_iOS_Promotion/0/\(tokenString)") { _, _ in }
            UserDefaults.standard.set(true, forKey: "IsNotificationRegistered")
        }
    }
}
#else
class AppDelegate: NSObject, WKApplicationDelegate {
    func applicationDidFinishLaunching() {
        SDImageCodersManager.shared.addCoder(SDImageWebPCoder.shared)
        SDImageCodersManager.shared.addCoder(SDImageSVGCoder.shared)
        SDImageCodersManager.shared.addCoder(SDImagePDFCoder.shared)
        SDImageCache.shared.config.shouldCacheImagesInMemory = false
        SDImageCache.shared.config.shouldUseWeakMemoryCache = true
        SDImageCache.shared.clearMemory()
        
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { isGrand, _ in
            DispatchQueue.main.async {
                if isGrand {
                    WKApplication.shared().registerForRemoteNotifications()
                }
            }
        }
        
        kariRequestAPI("/analyze/add/MLStatswatchOSAppStartupCount") { _, _ in }
    }
    
    func didRegisterForRemoteNotifications(withDeviceToken deviceToken: Data) {
        let tokenString = deviceToken.hexEncodedString()
        UserDefaults.standard.set(tokenString, forKey: "UserNotificationToken")
        if !UserDefaults.standard.bool(forKey: "IsNotificationRegistered") {
            kariRequestAPI("/apns/devtoken/add/KariBili_Watch_Promotion/0/\(tokenString)") { _, _ in }
            UserDefaults.standard.set(true, forKey: "IsNotificationRegistered")
        }
    }
}
#endif

public func updateBuvid() {
    requestJSON("https://api.bilibili.com/x/frontend/finger/spi") { respJson, isSuccess in
        if isSuccess {
            globalBuvid3 = respJson["data"]["b_3"].string ?? globalBuvid3
            globalBuvid4 = respJson["data"]["b_4"].string ?? globalBuvid4
            UserDefaults.standard.set(globalBuvid3, forKey: "GlobalBuvid3")
            UserDefaults.standard.set(globalBuvid4, forKey: "GlobalBuvid4")
        }
    }
}


func _currentGlobalSystemTime() -> String {
  let currentDate = Date()
  let dateFormatter = DateFormatter()
  dateFormatter.dateFormat = "HH:mm:ss"
  let formattedDate = dateFormatter.string(from: currentDate)
  return formattedDate
}
