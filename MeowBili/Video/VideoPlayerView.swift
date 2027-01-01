//
//
//  VideoPlayerView.swift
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

import AVKit
import SwiftUI
import Dynamic
import Combine
import DarockUI
import Alamofire
import AVFoundation
import DarockFoundation
import Compression
#if !os(watchOS)
import AZVideoPlayer
#endif

/// 弹幕加载状态放在引用盒子里：异步回调只认发起请求时的 generation，
/// 不再拿闭包里捕获的 @Binding videoCID 做比较，避免 CID 晚一拍回写时把有效弹幕回包丢掉
private final class KariDanmakuLoadState {
    var generation = 0
    var activeCID: Int64 = 0
}

struct VideoPlayerView: View {
    @Binding var videoDetails: [String: String]
    #if !os(watchOS)
    @Binding var isDanmakuEnabled: Bool
    #endif
    @Binding var videoLink: String
    @Binding var videoBvid: String
    @Binding var videoCID: Int64
    /// 起播彻底卡住时回调上一层重新解析，拿一份新的播放地址（不弹窗、不用手动返回重进）
    var onRelink: (() -> Void)? = nil
    /// 降档起播成功后，隔几秒回调上一层切回默认画质（只回切一次）
    var onRestoreQuality: (() -> Void)? = nil
    /// 上层每解析出一份播放地址就 +1：地址字符串和上一条完全相同时 onChange 不触发，
    /// 靠它把「刚解析完」这件事送进引擎，免得引擎白等 6 秒再自己重挂
    var playResolveToken: Int = 0
    #if !os(watchOS)
    @Binding var shouldPause: Bool
    @Binding var currentPlayTime: Double
    @Binding var willEnterGoodVideo: Bool
    #endif
    #if os(watchOS)
    @Environment(\.dismiss) private var dismiss
    #endif
    @AppStorage("DedeUserID") private var dedeUserID = ""
    @AppStorage("DedeUserID__ckMd5") private var dedeUserID__ckMd5 = ""
    @AppStorage("SESSDATA") private var sessdata = ""
    @AppStorage("bili_jct") private var biliJct = ""
    @AppStorage("IsShowNormalDanmaku") private var isShowNormalDanmaku = true
    @AppStorage("IsShowTopDanmaku") private var isShowTopDanmaku = true
    @AppStorage("IsShowBottomDanmaku") private var isShowBottomDanmaku = true
    #if !os(watchOS)
    @AppStorage("IsRecordHistory") private var isRecordHistory = true
    #else
    @AppStorage("RecordHistoryTime") private var recordHistoryTime = "into"
    @AppStorage("IsDanmakuEnabled") private var isDanmakuEnabled = true
    @AppStorage("IsVideoPlayerGestureEnabled") private var isVideoPlayerGestureEnabled = true
    @AppStorage("VideoPlayerGestureBehavior") private var videoPlayerGestureBehavior = "Play/Pause"
    @AppStorage("ExternalSound") private var externalSound = true
    @AppStorage("IsVideoBrightnessEnabled") private var isVideoBrightnessEnabled = true
    @AppStorage("VideoBrightnessDim") private var videoBrightnessDim = 0.0
    @State private var tabviewChoseTab = 1
    @State private var isFullScreen = false
    @State private var playbackSpeed = 1.0
    /// 长按右半边临时 2 倍速中：只改播放速率，不改用户设置里的倍速
    @State private var isLongPressFastForwarding = false
    @State private var jumpToInput = ""
    @State private var playerScale: CGFloat = 1.0
    @State private var playerScaledOffset = CGSizeZero
    @State private var playerScaledLastOffset = CGSizeZero
    @State private var cachedPlayerTimeControlStatus = AVPlayer.TimeControlStatus.paused
    /// 快退/快进按钮跟系统播放暂停键共用一套显隐：一起露出，5 秒无操作一起淡出
    @State private var seekControlsVisible = false
    /// 是否真正播放过：没播放过的时候系统不会露出播放键，快进快退也不该单独出现
    @State private var hasEverPlayed = false
    /// 已经回切过一次画质，避免「降档→回切→再降档」来回抖
    @State private var hasRestoredQuality = false
    @State private var qualityRestoreTask: Task<Void, Never>? = nil
    @State private var seekControlsHideTask: Task<Void, Never>? = nil
    /// 露出的延迟任务：系统控件比手指抬起晚一点才浮现，这里排队跟上
    @State private var seekControlsRevealTask: Task<Void, Never>? = nil
    /// seekTapViaUIKit：轻触去抖时间戳
    @State private var lastSeekToggleAt = Date.distantPast
    /// 上一次跳转的时间：同一次点击可能被自定义按钮和系统控制条各收一次，
    /// 连着跳两次会让 AVPlayer 多起一路音频（听起来就是同一个音频播两遍）
    @State private var lastSeekAt = Date.distantPast
    /// 双击快进快退时浮出的图标：一闪就淡出，界面上不留任何常驻按钮
    @State private var skipHintSymbol: String? = nil
    @State private var skipHintTask: Task<Void, Never>? = nil
    #endif
    /// 起播速率：watchOS 按设置里的倍速，其它平台固定 1.0。
    /// 必须放在平台分支外面——起播/重连这几处是跨平台代码，iOS 端也要能取到
    var startupPlaybackRate: Double {
        #if os(watchOS)
        return isLongPressFastForwarding ? 2.0 : playbackSpeed
        #else
        return 1.0
        #endif
    }
    @State private var currentTime: Double = 0.0
    @State private var playerTimer: Timer?
    @State private var playProgressTimer: Timer?
    /// 播放引擎：起播、卡死恢复、换地址全由它一条状态机决定，别处不再自己动播放器
    @StateObject private var engine = WatchPlaybackEngine()
    /// 视图层只读这一台播放器：整个生命周期不换对象，换地址只换 item
    private var player: AVPlayer { engine.player }
    @State private var isPlaybackErrorPresented = false
    /// 起播/卡死彻底失败时显示的原因（不再只剩黑屏）：由引擎的 phase 派生。
    /// 必须放在平台分支外面 —— .onReceive(engine.$phase) 那段是两端共用的代码
    @State private var playbackFailureText = ""
    @State private var isFinishedInit = false
    #if os(watchOS)
    @Environment(\.scenePhase) private var scenePhase
    #endif
    @State private var willBeginFullScreenPresentation = false
    @State private var showDanmakus = [[String: String]]()
    @State private var danmakuOffset: CGFloat = 0
    /// 弹幕请求代次与当前 CID
    @State private var danmakuLoadState = KariDanmakuLoadState()
    /// 正在用 bvid 补查 CID，防止重复请求
    @State private var resolvingDanmakuCIDBvid = ""
    /// 视频真正开始播放后才让弹幕出场：加载/缓冲阶段不要把弹幕静止地摆在画面中间
    @State private var hasStartedPlayback = false
    @State private var danmakuTicker = Timer.publish(every: 0.15, on: .main, in: .common).autoconnect()
    @State private var renderDanmakus = [DanmakuRenderItem]()
    @State private var didEnterGoodVideo = false
    var body: some View {
        Group {
            #if !os(watchOS)
            AZVideoPlayer(player: player, willBeginFullScreenPresentationWithAnimationCoordinator: willBeginFullScreen, willEndFullScreenPresentationWithAnimationCoordinator: willEndFullScreen, pausesWhenFullScreenPlaybackEnds: false)
                .overlay {
                    ZStack {
                        if isDanmakuEnabled {
                            GeometryReader { danmakuGeometry in
                                ZStack(alignment: .topLeading) {
                                    ForEach(visibleDanmakus) { danmaku in
                                        if danmaku.isRolling {
                                            if isShowNormalDanmaku {
                                                Text(danmaku.text)
                                                    .font(.system(size: danmakuFontSize))
                                                    .foregroundColor(Color(hex: danmaku.color))
                                                    .lineLimit(1)
                                                    .fixedSize()
                                                    .shadow(color: .black.opacity(0.5), radius: 1, x: 0, y: 1)
                                                    .position(danmakuPosition(for: danmaku, at: danmakuNow, in: danmakuGeometry.size))
                                            }
                                        } else if danmaku.isTop {
                                            if isShowTopDanmaku {
                                                Text(danmaku.text)
                                                    .font(.system(size: danmakuFontSize))
                                                    .foregroundColor(Color(hex: danmaku.color))
                                                    .lineLimit(1)
                                                    .fixedSize()
                                                    .shadow(color: .black.opacity(0.5), radius: 1, x: 0, y: 1)
                                                    .position(danmakuPosition(for: danmaku, at: danmakuNow, in: danmakuGeometry.size))
                                            }
                                        } else if danmaku.isBottom {
                                            if isShowBottomDanmaku {
                                                Text(danmaku.text)
                                                    .font(.system(size: danmakuFontSize))
                                                    .foregroundColor(Color(hex: danmaku.color))
                                                    .lineLimit(1)
                                                    .fixedSize()
                                                    .shadow(color: .black.opacity(0.5), radius: 1, x: 0, y: 1)
                                                    .position(danmakuPosition(for: danmaku, at: danmakuNow, in: danmakuGeometry.size))
                                            }
                                        }
                                    }
                                }
                                .animation(.linear(duration: 0.15), value: danmakuOffset)
                                .allowsHitTesting(false)
                            }
                        }
                    }
                }
            #else
            TabView(selection: $tabviewChoseTab) {
                VideoPlayer(player: player)
                    .ignoresSafeArea()
                    // seekTapViaUIKit：播放器被 ZoomableRepresent 包了一层 UIHostingController，
                    // 这里的 SwiftUI TapGesture 打不进那层，轻触收不到 —— 两个 10 秒键于是只在
                    // 暂停时冒出来，跟系统控制条对不上。轻触改到那一层的 UIKit 侧去识别
                    .withTouchZoomGesture(onPositionChange: { translation in
                        if playerScale > 1.1 {
                            playerScaledOffset = .init(width: playerScaledOffset.width + translation.x, height: playerScaledOffset.height + translation.y)
                        }
                    }, onScaleChange: { scale in
                        if scale >= 1.0 {
                            if scale == 1.0 {
                                // 松手复位：只有这一步带弹簧动画；捏合过程中直接跟手，避免逐帧动画拖滞
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                                    playerScale = 1.0
                                    playerScaledOffset = .zero
                                }
                            } else {
                                playerScale = scale
                            }
                        } else {
                            playerScale = 1.0
                        }
                        if scale <= 1.1 {
                            playerScaledOffset = .zero
                        }
                    }, onDoubleTap: { point in
                        handleSkipDoubleTap(at: point)
                    }, onLongPressBegan: { point in
                        handleLongPressFastForwardBegan(at: point)
                    }, onLongPressEnded: {
                        handleLongPressFastForwardEnded()
                    })
                    .overlay {
                        ZStack {
                            if isDanmakuEnabled && playerScale <= 1.02 {
                                GeometryReader { danmakuGeometry in
                                    ZStack(alignment: .topLeading) {
                                        ForEach(visibleDanmakus) { danmaku in
                                            Text(danmaku.text)
                                                .font(.system(size: danmakuFontSize))
                                                .foregroundColor(Color(hex: danmaku.color))
                                                .lineLimit(1)
                                                .fixedSize()
                                                .shadow(color: .black.opacity(0.5), radius: 1, x: 0, y: 1)
                                                .position(danmakuPosition(for: danmaku, at: danmakuNow, in: danmakuGeometry.size))
                                        }
                                    }
                                    .animation(.linear(duration: 0.15), value: danmakuOffset)
                                    .allowsHitTesting(false)
                                }
                            }
                            // 10 秒键不再做成常驻圆钮（挂在画面中央很生硬，AVKit 又不让塞进系统控制条）：
                            // 改成双击画面左/右半边快退/快进，动作时像系统那样浮一个图标再淡出
                            if let skipHintSymbol {
                                Image(systemName: skipHintSymbol)
                                    .font(.system(size: 28, weight: .semibold))
                                    .foregroundColor(.white)
                                    .padding(12)
                                    .background(.ultraThinMaterial, in: Circle())
                                    .allowsHitTesting(false)
                                    .transition(.opacity)
                            }
                            if !playbackFailureText.isEmpty {
                                VStack(spacing: 4) {
                                    Spacer()
                                    Text(playbackFailureText)
                                        .font(.system(size: 9))
                                        .foregroundColor(.white.opacity(0.72))
                                        .multilineTextAlignment(.center)
                                        .lineLimit(2)
                                        .padding(.horizontal, 6)
                                    // 卡死不用再返回重进：这里直接叫引擎换一份新地址重来
                                    Button("重试") {
                                        engine.retry()
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(.pink)
                                    .font(.system(size: 10))
                                    .padding(.bottom, 2)
                                }
                            }
                                }
                    }
                    .rotationEffect(.degrees(isFullScreen ? (WKInterfaceDevice.current().wristLocation == .left ? 90 : -90) : 0))
                    .frame(
                        width: isFullScreen ? WKInterfaceDevice.current().screenBounds.height : nil,
                        height: isFullScreen ? WKInterfaceDevice.current().screenBounds.width : nil
                    )
                    .offset(y: isFullScreen ? 19 : 0)
                    .scaleEffect(playerScale)
                    .ignoresSafeArea()
                    .offset(playerScaledOffset)
                    .animation(.smooth, value: cachedPlayerTimeControlStatus)
                    ._statusBarHidden(true)
                    .tag(1)
                List {
                    Section {
                        Button(action: {
                            isFullScreen.toggle()
                            tabviewChoseTab = 1
                        }, label: {
                            Label(
                                isFullScreen ? "恢复" : "全屏",
                                systemImage: isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.down.left.and.arrow.up.right"
                            )
                        })
                    } header: {
                        Text("画面")
                    }
                    Section {
                        Toggle(isOn: $isDanmakuEnabled) { Text("启用") }
                    } header: {
                        Text("弹幕")
                    }
                    Section {
                        HStack(spacing: 12) {
                            VolumeControlView()
                                .frame(width: 46, height: 46)
                            Text("轻触后滑动数码表冠")
                        }
                        .listRowBackground(Color.clear)
                    } header: {
                        Text("声音")
                    }
                    if isVideoBrightnessEnabled {
                        Section {
                            HStack(spacing: 12) {
                                // 与上方系统音量控件同一套尺寸：外框 46、视觉外径 40，环大小和文字间隔才一致
                                VideoBrightnessRingView(dim: $videoBrightnessDim, diameter: 39)
                                    .frame(width: 46, height: 46)
                                Text("轻触后滑动数码表冠")
                            }
                            .listRowBackground(Color.clear)
                        } header: {
                            Text("亮度")
                        }
                    }
                    Section {
                        Picker("播放倍速", selection: $playbackSpeed) {
                            Text("0.5x").tag(0.5)
                            Text("0.75x").tag(0.75)
                            Text("1x").tag(1.0)
                            Text("1.5x").tag(1.5)
                            Text("2x").tag(2.0)
                            Text("3x").tag(3.0)
                            Text("5x").tag(5.0)
                        }
                        .onChange(of: playbackSpeed) {
                            // 倍速也要告诉引擎：它自己拉起播放时按这个速率，否则一卡就掉回 1.0
                            engine.updatePlaybackRate(playbackSpeed)
                            player.rate = Float(playbackSpeed > 0.05 ? playbackSpeed : 1.0)
                        }
                        TextField("跳转到...(秒)", text: $jumpToInput) {
                            if let jt = Double(jumpToInput) {
                                seek(to: jt)
                            }
                            jumpToInput = ""
                        }
                        Button(action: {
                            seek(by: 10)
                        }, label: {
                            Label("快进 10 秒", systemImage: "goforward.10")
                        })
                        Button(action: {
                            seek(by: -10)
                        }, label: {
                            Label("快退 10 秒", systemImage: "gobackward.10")
                        })
                    } header: {
                        Text("播放")
                    }
                }
                .tag(2)
            }
            // 分页点固定 .never：原来跟着播放状态切 .always/.never，每播一次/停一次
            // 就等于把整个 TabView 的样式改一遍，页里的播放控件跟着重建，
            // 表现就是「点播放立刻又暂停」
            .tabViewStyle(.page(indexDisplayMode: .never))
            .toolbar(.hidden, for: .navigationBar)
            .ignoresSafeArea()
            .accessibilityQuickAction(style: .prompt) {
                if isVideoPlayerGestureEnabled {
                    Button(action: {
                        switch videoPlayerGestureBehavior {
                        case "Play/Pause":
                            if player.timeControlStatus == .playing {
                                player.pause()
                            } else if player.timeControlStatus == .paused {
                                player.play()
                            }
                        case "Pause/Exit":
                            if player.timeControlStatus == .playing {
                                player.pause()
                            } else if player.timeControlStatus == .paused {
                                dismiss()
                            }
                        case "Exit":
                            player.pause()
                            dismiss()
                        case "Exit App":
                            exit(0)
                        default:
                            break
                        }
                    }, label: {
                        Text("PlayerGesture")
                    })
                }
            }
            .onReceive(player.publisher(for: \.timeControlStatus)) { status in
                if _slowPath(status != cachedPlayerTimeControlStatus) {
                    cachedPlayerTimeControlStatus = status
                    // 跟系统播放暂停键同步：暂停/缓冲时露出并 5 秒后淡出，开始播放时立刻收起
                    if status == .playing {
                        // 这里不要再把 automaticallyWaitsToMinimizeStalling 切回 true：
                        // 一开自动等待，缓冲稍抖系统就把速率清零（播放键又变回 ▶），
                        // 用户看到的就是「点播放自动暂停」。出首帧后一律保持 false，
                        // 让它继续播、由下面的缓冲监管兜住
                        hasEverPlayed = true
                        hideSeekControlsNow()
                    } else if status == .waitingToPlayAtSpecifiedRate {
                        // 缓冲中系统那边是转圈不是播放键，快进快退也不挂着
                        hideSeekControlsNow()
                    } else if hasEverPlayed {
                        // 播放过之后被暂停：这时候系统才露出播放键，跟着一起露出
                        revealSeekControls()
                    } else {
                        // 刚进播放器、还在解析或首帧未出：系统控件没出来，这里也不显示
                        hideSeekControlsNow()
                    }
                }
            }
            #endif
        }
        #if os(watchOS)
        .overlay {
            // 亮度蒙层盖在整个播放页上：连同播放控件、右划菜单一起变暗
            if isVideoBrightnessEnabled && videoBrightnessDim > 0.001 {
                Color.black
                    .opacity(videoBrightnessDim)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
        }
        // noStartingOverlay：底部的「正在起播…」转圈弹窗整段删掉（用户要求），
        // hasStartedPlayback 状态保留给回切画质 / 看门狗 / 失败重连用
        #endif
        .onReceive(player.publisher(for: \.timeControlStatus)) { status in
            if status == .playing && !hasStartedPlayback {
                hasStartedPlayback = true
                // 音轨已在 readyToPlay 掐过；这里再动一次 AVPlayer 会重准备一遍，
                // 表现就是「画面都出来了又黑一下」，所以这里只留降档回切
                scheduleQualityRestore()
            }
        }
        .onChange(of: playResolveToken) {
            // 地址字符串没变也会走到这里：引擎按同一条地址换一条新连接重挂 item
            if let url = VideoPlaybackURL.parse(videoLink) {
                engine.deliverFreshLink(url)
            }
        }
        #if os(watchOS)
        .onChange(of: tabviewChoseTab) {
            if tabviewChoseTab != 1 {
                handleLongPressFastForwardEnded()
            }
        }
        #endif
        // 失败原因由引擎给：引擎判定「地址彻底失效」才显示，起来就自动清掉
        .onReceive(engine.$phase) { phase in
            playbackFailureText = engine.failureMessage ?? ""
            if phase == .playing {
                playbackFailureText = ""
            }
        }
        .onAppear {
            if !isFinishedInit {
                guard let url = VideoPlaybackURL.parse(videoLink) else {
                    isPlaybackErrorPresented = true
                    return
                }
                isFinishedInit = true
                
                #if os(watchOS)
                // 音频模式的播放器是全局单例：它还挂着同一个视频的音频时再播视频，
                // 听到的就是「同一个音频播两遍」，进播放器先把它停掉
                globalAudioPlayer.pause()
                ConfigureWatchAudioSession()
                #endif
                
                // 起播交给引擎：只挂 item、不换 player，卡死由它自己分级恢复
                let resumeTime = UserDefaults.standard.double(forKey: "\(videoBvid)\(videoCID)PlayTime")
                engine.onNeedFreshLink = { onRelink?() }
                engine.maxRelinkAttempts = 3
                engine.load(url: url, resumeTime: resumeTime, playbackRate: startupPlaybackRate)
                
//                if let coverData = try? Data(contentsOf: URL(string: videoDetails["Pic"] ?? "") ?? URL(string: "http://example.com")!) {
//                    let cover = UIImage(data: coverData) ?? UIImage()
//                    NowPlayingExtension.setPlayingInfoTitle(videoDetails["Title"]!, artist: videoDetails["UP"]!, artwork: cover)
//                }
                
                let headers: HTTPHeaders = [
                    "cookie": "SESSDATA=\(sessdata); buvid3=\(globalBuvid3); buvid4=\(globalBuvid4)"
                ]
                
                #if !os(watchOS)
                if isRecordHistory {
                    AF.request("https://api.bilibili.com/x/click-interface/web/heartbeat", method: .post, parameters: ["bvid": videoBvid, "mid": dedeUserID, "type": 3, "dt": 2, "play_type": 2, "csrf": biliJct], headers: headers).response { response in
                    }
                    
                    playerTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { _ in
                        let headers: HTTPHeaders = [
                            "cookie": "SESSDATA=\(sessdata); buvid3=\(globalBuvid3); buvid4=\(globalBuvid4)"
                        ]
                        AF.request("https://api.bilibili.com/x/click-interface/web/heartbeat", method: .post, parameters: ["bvid": videoBvid, "mid": dedeUserID, "played_time": Int(player.currentTime().seconds), "type": 3, "dt": 2, "play_type": 0, "csrf": biliJct], headers: headers).response { response in
                        }
                    }
                }
                #else
                if recordHistoryTime == "play" {
                    AF.request("https://api.bilibili.com/x/click-interface/web/heartbeat", method: .post, parameters: ["bvid": videoBvid, "mid": dedeUserID, "type": 3, "dt": 2, "play_type": 2, "csrf": biliJct], headers: headers).response { response in
                    }
                }
                #endif
                
                resetDanmakuForNewPlayback()
                
                playProgressTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { _ in
                    if (player.currentItem?.duration.seconds ?? 0) - player.currentTime().seconds > 10 {
                        UserDefaults.standard.set(player.currentTime().seconds, forKey: "\(videoBvid)\(videoCID)PlayTime")
                    } else {
                        UserDefaults.standard.removeObject(forKey: "\(videoBvid)\(videoCID)PlayTime")
                    }
                }
            }
        }
        #if os(watchOS)
        .onChange(of: scenePhase) {
            if scenePhase == .active {
                activateWatchAudioSession(3)
            } else if scenePhase == .background {
                // 开关开着（longFormAudio）时后台直接续播，不能重设分类免得被掐停；
                // 开关关着时后台会暂停，这里保留会话与「播放中」登记，方便从系统播放中手动继续
                if !externalSound {
                    ConfigureWatchAudioSession()
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { notification in
            guard let rawType = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
            if type == .ended {
                ConfigureWatchAudioSession()
                let rawOptions = (notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0
                if AVAudioSession.InterruptionOptions(rawValue: rawOptions).contains(.shouldResume) {
                    player.play()
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { _ in
            // 蓝牙耳机重连或断开后，旧会话的激活会失效，这里补一次
            ConfigureWatchAudioSession()
        }
        #endif
        .onDisappear {
            danmakuLoadState.generation += 1
            danmakuLoadState.activeCID = 0
            #if os(watchOS)
            // 长按快进中离场：先把临时倍速恢复，再停引擎
            handleLongPressFastForwardEnded()
            // 离场把引擎整条停掉：监视循环、待返回的 seek、挂着的 item 一起收干净，
            // 否则再进来时旧循环还在跑，会跟新的一次起播抢播放器
            engine.stop()
            #endif
            #if !os(watchOS)
            guard !willBeginFullScreenPresentation else {
                willBeginFullScreenPresentation = false
                return
            }
            if willEnterGoodVideo {
                didEnterGoodVideo = true
                willEnterGoodVideo = false
                player.pause()
                return
            }
            #endif
            playerTimer?.invalidate()
            playProgressTimer?.invalidate()
            player.pause()
            if (player.currentItem?.duration.seconds ?? 0) - player.currentTime().seconds > 10 {
                UserDefaults.standard.set(player.currentTime().seconds, forKey: "\(videoBvid)\(videoCID)PlayTime")
            } else {
                UserDefaults.standard.removeObject(forKey: "\(videoBvid)\(videoCID)PlayTime")
            }
        }
        .onChange(of: videoLink) {
            guard let url = VideoPlaybackURL.parse(videoLink) else {
                player.pause()
                isPlaybackErrorPresented = true
                return
            }
            isPlaybackErrorPresented = false
            // 地址变了（上层重新解析）：交给引擎，从真实进度接着播。
            // 就算字符串和上一条一模一样也走这里 —— 引擎拿同一条地址重挂 item，
            // 换掉那条已经死掉的连接；连续拿回同一条它才会报错，不会再无限循环。
            engine.deliverFreshLink(url)
            
            resetDanmakuForNewPlayback()
        }
        .onChange(of: videoCID) { _, newValue in
            guard newValue > 0 else { return }
            guard danmakuLoadState.activeCID != newValue else { return }
            showDanmakus.removeAll()
            renderDanmakus.removeAll()
            danmakuOffset = 0
            UpdateDanmaku()
        }
        .onReceive(player.periodicTimePublisher()) { time in
            #if !os(watchOS)
            currentPlayTime = time.seconds
            #endif
            currentTime = time.seconds
        }
        .onReceive(danmakuTicker) { _ in
            // 状态发布订阅极端情况下会错过 playing 那一拍，这里兜底：
            // 只要播放器确实在播就允许弹幕出场，不会因为 hasStartedPlayback 卡在 false 一直不显示
            if !hasStartedPlayback && player.timeControlStatus == .playing {
                hasStartedPlayback = true
            }
            if isDanmakuEnabled {
                syncDanmakuOffset()
            }
        }
        #if !os(watchOS)
        .onChange(of: shouldPause) {
            if shouldPause {
                player.pause()
                shouldPause = false
            }
        }
        #endif
        .alert("无法播放视频", isPresented: $isPlaybackErrorPresented) {
            Button("好", role: .cancel) {}
        } message: {
            Text("播放地址无效，请返回重试或更换解析源。")
        }
    }
    
    /// 降档起播成功、稳几秒后再回切默认画质：先把当前进度写进 UserDefaults，
    /// 新地址回来时 onChange 的续播逻辑会直接从这一段接着播
    func scheduleQualityRestore() {
        #if os(watchOS)
        guard onRestoreQuality != nil, !hasRestoredQuality else { return }
        qualityRestoreTask?.cancel()
        qualityRestoreTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if Task.isCancelled { return }
            guard !hasRestoredQuality,
                  hasStartedPlayback,
                  player.timeControlStatus == .playing else { return }
            let now = player.currentTime().seconds
            guard now.isFinite, now > 1 else { return }
            UserDefaults.standard.set(now, forKey: "\(videoBvid)\(videoCID)PlayTime")
            hasRestoredQuality = true
            onRestoreQuality?()
        }
        #endif
    }

    #if os(watchOS)
    func ConfigureWatchAudioSession() {
        // 设置里的「允许后台播放」开关：开启时用 longFormAudio（切到其他 App 后台继续播），关闭时用普通播放会话
        configureWatchAudioSession(longFormAudio: externalSound)
    }
    #endif
    /// 当前播放时间（danmakuOffset 与弹幕时间同一条时间轴，50pt/s）
    var danmakuNow: Double {
        Double(danmakuOffset) / 50
    }
    
    var danmakuScreenWidth: CGFloat {
        #if os(watchOS)
        WKInterfaceDevice.current().screenBounds.width
        #else
        UIScreen.main.bounds.width
        #endif
    }
    
    var danmakuLaneCount: Int {
        #if os(watchOS)
        5
        #else
        6
        #endif
    }
    
    var danmakuFontSize: CGFloat {
        #if os(watchOS)
        12
        #else
        14
        #endif
    }
    
    var danmakuLineHeight: CGFloat {
        #if os(watchOS)
        // 12pt 字用 14 的行高，五行弹幕只占 70pt，不再把画面中间大片盖住
        14
        #else
        21
        #endif
    }
    
    var danmakuTopInset: CGFloat {
        #if os(watchOS)
        6
        #else
        10
        #endif
    }
    
    var danmakuBottomInset: CGFloat {
        #if os(watchOS)
        6
        #else
        24
        #endif
    }
    
    /// 弹幕纵向位置：滚动/顶部从上往下排，底部固定从屏幕底往上排
    #if os(watchOS)
    /// 跳转到指定秒数：钳在可播区间内，NaN/非法值兜底，播完再跳也不会卡在片尾黑屏
    func seek(to seconds: Double) {
        guard player.currentItem != nil else { return }
        // 0.12 秒内的重复跳转只认第一次：手指点一下，Button 与系统控制条可能各打一次，
        // 连着两次 seek 在手表上会让同一条音轨再起一路输出 = 双音轨
        let now = Date()
        guard now.timeIntervalSince(lastSeekAt) >= 0.12 else { return }
        lastSeekAt = now
        let duration = player.currentItem?.duration.seconds ?? 0
        var target = seconds
        if !target.isFinite {
            target = 0
        }
        if duration.isFinite && duration > 0 {
            // 别正好落在片尾，否则会立刻播完：黑屏、显示暂停、点播放又立刻停
            let upper = Swift.max(duration - 0.4, 0)
            if target > upper {
                target = upper
            }
        }
        target = Swift.max(target, 0)
        let resume = player.timeControlStatus == .playing || cachedPlayerTimeControlStatus == .playing
        // 音轨在 readyToPlay 已经掐过，跳转前不再动它：
        // 播放中改音轨等于让 AVPlayer 重准备一遍（画面黑一下、声音叠一下）
        // 容差 seek：零容差在手表上要精确落到某帧，网络流会一直等数据，表现就是拖动后卡住
        player.seek(to: CMTime(seconds: target, preferredTimescale: 60000),
                    toleranceBefore: Self.resumeSeekTolerance,
                    toleranceAfter: Self.resumeSeekTolerance) { _ in
            if resume {
                player.startPlaybackNow(rate: startupPlaybackRate)
            }
        }
    }

    /// 相对当前进度快进/快退：只有暂停时允许，播放中不响应
    func seek(by delta: Double) {
        guard player.timeControlStatus == .paused else { return }
        let now = player.currentTime().seconds
        let base = now.isFinite ? now : 0
        seek(to: base + delta)
    }

    /// 长按画面右侧区域（物理屏幕右半边里靠外侧的 1/2，即右侧 1/4 竖向长条，上下全高）：
    /// 播放中临时切 2 倍速，松手恢复设置里的倍速，类似抖音长按快进。
    func handleLongPressFastForwardBegan(at point: CGPoint) {
        guard !isLongPressFastForwarding else { return }
        guard point.x.isFinite, point.x >= 0.75 else { return }
        guard player.currentItem != nil, player.timeControlStatus != .paused else { return }
        isLongPressFastForwarding = true
        engine.updatePlaybackRate(2.0)
        player.rate = 2.0
    }

    func handleLongPressFastForwardEnded() {
        guard isLongPressFastForwarding else { return }
        isLongPressFastForwarding = false
        engine.updatePlaybackRate(playbackSpeed)
        if player.timeControlStatus != .paused {
            player.rate = Float(playbackSpeed > 0.05 ? playbackSpeed : 1.0)
        }
    }

    /// 双击画面：左半边的外侧 1/2（左侧 1/4 竖向长条）快退 10 秒，
    /// 右半边的外侧 1/2（右侧 1/4 竖向长条）快进 10 秒；中间区域不响应。
    /// point 已按窗口（物理屏幕）宽高归一化到 0...1，全屏旋转后也仍按物理屏幕左右判定。
    func handleSkipDoubleTap(at point: CGPoint) {
        // 前进/后退只在暂停时可用，播放中双击不响应
        guard player.timeControlStatus == .paused else { return }
        let visualX = point.x
        guard visualX.isFinite else { return }
        let isForward: Bool
        if visualX <= 0.25 {
            isForward = false
        } else if visualX >= 0.75 {
            isForward = true
        } else {
            return
        }
        // 双击只负责快进快退：顺手把可能被这一下带起来的缩放按回原比例
        if playerScale != 1.0 {
            playerScale = 1.0
            playerScaledOffset = .zero
            playerScaledLastOffset = .zero
        }
        seek(by: isForward ? 10 : -10)
        showSkipHint(isForward: isForward)
    }

    /// 一闪而过的「±10 秒」提示：0.9 秒后自己淡出，不留常驻 UI
    func showSkipHint(isForward: Bool) {
        skipHintTask?.cancel()
        skipHintSymbol = isForward ? "goforward.10" : "gobackward.10"
        skipHintTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 900_000_000)
            if Task.isCancelled { return }
            withAnimation(.easeIn(duration: 0.2)) {
                skipHintSymbol = nil
            }
        }
    }

    /// 与系统播放暂停键共用同一套显隐：同一刻露出、同一刻淡出
    /// 系统控件在手指抬起后要过一小段才浮现，这里延后 0.18 秒跟上，避免两个 10 秒键抢先冒出来
    func showSeekControls() {
        guard !seekControlsVisible, seekControlsRevealTask == nil else { return }
        seekControlsHideTask?.cancel()
        seekControlsHideTask = nil
        seekControlsRevealTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 180_000_000)
            seekControlsRevealTask = nil
            if Task.isCancelled { return }
            guard !seekControlsVisible else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                seekControlsVisible = true
            }
            scheduleSeekControlsAutoHide()
        }
    }

    /// 一次露出周期只从进入露出的那一刻算起：中途暂停/缓冲等状态变化不再把计时重置成满额
    func scheduleSeekControlsAutoHide() {
        seekControlsHideTask?.cancel()
        seekControlsHideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_750_000_000)
            seekControlsHideTask = nil
            if Task.isCancelled { return }
            withAnimation(.easeIn(duration: 0.2)) {
                seekControlsVisible = false
            }
        }
    }

    /// 播放状态驱动的露出（播放过之后被暂停）：已经在露出周期里就不再动它
    func revealSeekControls() {
        guard !seekControlsVisible, seekControlsRevealTask == nil else { return }
        showSeekControls()
    }

    /// 轻触：系统控件是「一次点开、再点收起」，两个 10 秒键跟它同一套
    /// seekTapViaUIKit：加 0.25 秒去抖 —— 万一同一拍被 UIKit 和 SwiftUI 两条路都收到，
    /// 也只翻转一次，不会互相抵消
    func toggleSeekControlsForTap() {
        let now = Date()
        if now.timeIntervalSince(lastSeekToggleAt) < 0.25 { return }
        lastSeekToggleAt = now
        if seekControlsVisible || seekControlsRevealTask != nil {
            hideSeekControlsNow()
        } else {
            showSeekControls()
        }
    }

    /// 系统控件收起（开始播放）时立刻消失，还没冒出来的延迟露出也一并取消
    func hideSeekControlsNow() {
        seekControlsRevealTask?.cancel()
        seekControlsRevealTask = nil
        seekControlsHideTask?.cancel()
        seekControlsHideTask = nil
        guard seekControlsVisible else { return }
        withAnimation(.easeIn(duration: 0.18)) {
            seekControlsVisible = false
        }
    }
    #endif

    /// 快退 / 快进按钮：视觉仍是 30pt 圆，热区放大到 44pt，手指更容易点中
    func seekButtonIcon(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 17, weight: .semibold))
            .foregroundColor(.white)
            .frame(width: 44, height: 44)
            .background(
                Circle()
                    .fill(Color.white.opacity(0.22))
                    .frame(width: 30, height: 30)
            )
            .contentShape(Rectangle())
    }

    /// 弹幕位置：以前在 .position(x:y:) 里直接嵌 xCenter/danmakuY 两层调用，
    /// 整个 body 的类型检查会超时（xcodebuild 报 unable to type-check in reasonable time），
    /// 这里先算成一个 CGPoint，body 里只剩一次普通函数调用
    func danmakuPosition(for danmaku: DanmakuRenderItem, at now: Double, in size: CGSize) -> CGPoint {
        let x: CGFloat = danmaku.isRolling
            ? danmaku.xCenter(at: now, screenWidth: size.width)
            : size.width / 2
        return CGPoint(x: x, y: danmakuY(for: danmaku, in: size))
    }

    func danmakuY(for danmaku: DanmakuRenderItem, in size: CGSize) -> CGFloat {
        if danmaku.isBottom {
            return size.height - danmakuBottomInset - CGFloat(danmaku.lane) * danmakuLineHeight - danmakuLineHeight / 2
        }
        return danmakuTopInset + CGFloat(danmaku.lane) * danmakuLineHeight + danmakuLineHeight / 2
    }
    
    /// 当前这一刻该显示的弹幕（滚动弹幕按出屏时间算，顶部/底部固定 5 秒）
    var visibleDanmakus: [DanmakuRenderItem] {
        guard hasStartedPlayback else { return [] }
        let now = danmakuNow
        let width = danmakuScreenWidth
        return renderDanmakus.filter { $0.lane >= 0 && $0.isVisible(at: now, screenWidth: width) }
    }
    
    /// 单行文本宽度估算：中文按一个字宽、西文按 0.55 字宽，够用来分轨算速度
    func danmakuTextWidth(_ text: String, fontSize: CGFloat) -> CGFloat {
        var width: CGFloat = 0
        for scalar in text.unicodeScalars {
            width += scalar.value < 0x2E80 ? fontSize * 0.55 : fontSize
            if width > 6000 {
                break
            }
        }
        return max(width, fontSize)
    }
    
    /// 后面的弹幕更快时，会不会在屏幕上追上前一条的尾巴
    func danmakuWillOvertake(_ danmaku: DanmakuRenderItem, tail: DanmakuRenderItem, screenWidth: CGFloat) -> Bool {
        if danmaku.speed <= tail.speed {
            return false
        }
        let danmakuLeaving = danmaku.appear + (Double(screenWidth) + Double(danmaku.width)) / danmaku.speed
        let tailLeaving = tail.appear + (Double(screenWidth) + Double(tail.width)) / tail.speed
        let endTime = min(danmakuLeaving, tailLeaving)
        if endTime <= danmaku.appear {
            return false
        }
        let danmakuHead = (endTime - danmaku.appear) * danmaku.speed
        let tailEdge = (endTime - tail.appear) * tail.speed - Double(tail.width)
        return danmakuHead > tailEdge - 6
    }
    
    /// 选轨：只挑整条放得下的轨道；全都占住时宁可丢掉这条，也不硬塞造成叠字
    func danmakuLane(for danmaku: DanmakuRenderItem, tails: [DanmakuRenderItem?], screenWidth: CGFloat) -> Int? {
        let gap = 16.0
        var bestLane: Int?
        var bestEdge = -Double.infinity
        for (index, tail) in tails.enumerated() {
            guard let tail else {
                return index
            }
            if tail.speed <= 0 {
                // 这条轨道正被顶部固定弹幕占着（5 秒），滚动弹幕不能穿过去
                if danmaku.appear >= tail.appear + 5 {
                    return index
                }
                continue
            }
            let tailEdge = (danmaku.appear - tail.appear) * tail.speed - Double(tail.width)
            if tailEdge >= gap, !danmakuWillOvertake(danmaku, tail: tail, screenWidth: screenWidth) {
                return index
            }
            if tailEdge > bestEdge {
                bestEdge = tailEdge
                bestLane = index
            }
        }
        // 只有前一条整条进了屏幕才复用这条轨道，一点都不压；再挤就丢弃
        if let bestLane, bestEdge >= 0 {
            return bestLane
        }
        return nil
    }
    
    /// 固定弹幕显示 5 秒；顶部固定弹幕和滚动弹幕共用同一批轨道，避免上下压字
    func fixedDanmakuLane(for danmaku: DanmakuRenderItem, tails: [DanmakuRenderItem?], screenWidth: CGFloat, laneLimit: Int) -> Int? {
        let count = min(laneLimit, tails.count)
        for index in 0..<count {
            guard let tail = tails[index] else {
                return index
            }
            if tail.speed <= 0 {
                if tail.appear + 5 <= danmaku.appear {
                    return index
                }
                continue
            }
            // 轨道上那条滚动弹幕得整条走完才算让出轨道
            if tail.appear + (Double(screenWidth) + Double(tail.width)) / tail.speed <= danmaku.appear {
                return index
            }
        }
        return nil
    }
    
    /// 把原始弹幕一次性排好版：单行宽度、速度、轨道都算好，渲染时只管画
    func RelayoutDanmakus() {
        let screenWidth = danmakuScreenWidth
        let baseSpeed = 50.0
        let fastSpeed = 60.0
        var items = [DanmakuRenderItem]()
        items.reserveCapacity(showDanmakus.count)
        for (index, raw) in showDanmakus.enumerated() {
            guard let appear = Double(raw["Appear"] ?? ""),
                  let color = Int(raw["Color"] ?? ""),
                  let type = Int(raw["Type"] ?? "") else {
                continue
            }
            let text = (raw["Text"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                continue
            }
            let width = danmakuTextWidth(text, fontSize: danmakuFontSize)
            // 比屏幕还长的弹幕稍微快一点，别在屏幕上磨太久；固定弹幕用 0 表示只占轨道不移动
            let speed: Double = (type == 1 || type == 2 || type == 3)
                ? (Double(width) > Double(screenWidth) * 0.9 ? fastSpeed : baseSpeed)
                : 0
            items.append(DanmakuRenderItem(id: index, text: text, color: color, type: type,
                                           appear: appear, lane: 0, speed: speed, width: width))
        }
        items.sort { $0.appear < $1.appear }
        var laneTails = [DanmakuRenderItem?](repeating: nil, count: danmakuLaneCount)
        var bottomTails = [DanmakuRenderItem?](repeating: nil, count: 3)
        for i in items.indices {
            if items[i].isRolling {
                if let lane = danmakuLane(for: items[i], tails: laneTails, screenWidth: screenWidth) {
                    items[i].lane = lane
                    laneTails[lane] = items[i]
                } else {
                    // 塞不下就丢掉这条，绝不压在别人身上
                    items[i].lane = -1
                }
            } else if items[i].isTop {
                if let lane = fixedDanmakuLane(for: items[i], tails: laneTails, screenWidth: screenWidth, laneLimit: 3) {
                    items[i].lane = lane
                    laneTails[lane] = items[i]
                } else {
                    items[i].lane = -1
                }
            } else {
                if let lane = fixedDanmakuLane(for: items[i], tails: bottomTails, screenWidth: screenWidth, laneLimit: 3) {
                    items[i].lane = lane
                    bottomTails[lane] = items[i]
                } else {
                    items[i].lane = -1
                }
            }
        }
        renderDanmakus = items
    }
    
    /// 弹幕位移只跟播放时间成正比：暂停/缓冲时时间不动，弹幕就停在原地
    func syncDanmakuOffset() {
        let seconds = player.currentTime().seconds
        guard seconds.isFinite else { return }
        let target = CGFloat(seconds * 50)
        if abs(target - danmakuOffset) > 300 {
            // 拖进度条 / 跳转：直接归位，别拉出一条长线
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                danmakuOffset = target
            }
        } else if target != danmakuOffset {
            danmakuOffset = target
        }
    }
    
    func resetDanmakuForNewPlayback() {
        danmakuLoadState.generation += 1
        danmakuLoadState.activeCID = 0
        resolvingDanmakuCIDBvid = ""
        showDanmakus.removeAll()
        renderDanmakus.removeAll()
        danmakuOffset = 0
        hasStartedPlayback = false
        UpdateDanmaku()
    }

    func UpdateDanmaku() {
        let requestedCID = videoCID
        // 第三方解析源 / 官方 HTML5 起播时可能还没拿到 CID（分P信息尚未回包），先补查 CID 再拉弹幕
        guard requestedCID > 0 else {
            resolveVideoCIDIfNeeded()
            return
        }
        guard requestedCID != danmakuLoadState.activeCID else { return }
        startDanmakuRequest(cid: requestedCID)
    }

    func startDanmakuRequest(cid: Int64) {
        danmakuLoadState.generation += 1
        danmakuLoadState.activeCID = cid
        let generation = danmakuLoadState.generation
        // 新版分段弹幕接口每 6 分钟一包、单包最多 6000 条，并会按登录态返回完整弹幕；
        // 未登录时该接口只给部分弹幕，反而不如旧接口，所以未登录继续走旧 XML
        if sessdata.isEmpty {
            requestDanmaku(cid: cid, attempt: 0, generation: generation)
        } else {
            requestDanmakuSegments(cid: cid, segmentIndex: 1, collected: [], generation: generation, retry: 0)
        }
    }

    /// 分段拉取新版弹幕（seg.so）：每段 6 分钟，直到服务端返回空包 / 304 或达到上限
    func requestDanmakuSegments(cid: Int64, segmentIndex: Int, collected: [[String: String]], generation: Int, retry: Int, previousFailures: Int = 0) {
        guard generation == danmakuLoadState.generation else { return }
        guard segmentIndex <= 40 else {
            finishDanmakuSegments(collected: collected, cid: cid, generation: generation)
            return
        }
        let url = "https://api.bilibili.com/x/v2/dm/web/seg.so?type=1&oid=\(cid)&segment_index=\(segmentIndex)"
        let headers: HTTPHeaders = [
            "cookie": danmakuCookieValue,
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
            "Referer": "https://www.bilibili.com/"
        ]
        AF.request(url, headers: headers).response { response in
            guard generation == self.danmakuLoadState.generation else { return }
            let status = response.response?.statusCode ?? 0
            let data = response.data ?? Data()
            // 超出视频时长的分段服务端返回 304 / 空响应，说明已经取完
            if status == 304 || data.isEmpty {
                self.finishDanmakuSegments(collected: collected, cid: cid, generation: generation)
                return
            }
            guard status == 200 else {
                self.retryDanmakuSegment(cid: cid, segmentIndex: segmentIndex, collected: collected, generation: generation, retry: retry, previousFailures: previousFailures)
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let parsed = parseDanmakuProtoSegment(data)
                DispatchQueue.main.async {
                    guard generation == self.danmakuLoadState.generation else { return }
                    guard let parsed = parsed else {
                        self.retryDanmakuSegment(cid: cid, segmentIndex: segmentIndex, collected: collected, generation: generation, retry: retry, previousFailures: previousFailures)
                        return
                    }
                    let merged = collected + parsed
                    // 该段只有特殊弹幕 / 没有普通弹幕时也继续往后翻，不能提前停
                    self.requestDanmakuSegments(cid: cid, segmentIndex: segmentIndex + 1, collected: merged, generation: generation, retry: 0, previousFailures: 0)
                }
            }
        }
    }

    var danmakuCookieValue: String {
        var parts = ["buvid3=\(globalBuvid3)", "buvid4=\(globalBuvid4)"]
        if !sessdata.isEmpty {
            parts.insert("SESSDATA=\(sessdata)", at: 0)
        }
        return parts.joined(separator: "; ")
    }

    func retryDanmakuSegment(cid: Int64, segmentIndex: Int, collected: [[String: String]], generation: Int, retry: Int, previousFailures: Int) {
        guard generation == danmakuLoadState.generation else { return }
        if retry < 2 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                guard generation == self.danmakuLoadState.generation else { return }
                self.requestDanmakuSegments(cid: cid, segmentIndex: segmentIndex, collected: collected, generation: generation, retry: retry + 1, previousFailures: previousFailures)
            }
        } else if segmentIndex == 1 && collected.isEmpty && previousFailures == 0 {
            // 第一段就失败，退回旧接口兜底
            requestDanmaku(cid: cid, attempt: 0, generation: generation)
        } else if previousFailures >= 1 || segmentIndex >= 40 {
            // 连续两段都失败就不无限空转，先把已拿到的弹幕显示出来
            finishDanmakuSegments(collected: collected, cid: cid, generation: generation)
        } else {
            // 中间某一段偶发失败就跳过它继续取后面的，别让视频后半段整段没弹幕
            requestDanmakuSegments(cid: cid, segmentIndex: segmentIndex + 1, collected: collected, generation: generation, retry: 0, previousFailures: previousFailures + 1)
        }
    }

    func finishDanmakuSegments(collected: [[String: String]], cid: Int64, generation: Int) {
        guard generation == danmakuLoadState.generation else { return }
        if collected.isEmpty {
            requestDanmaku(cid: cid, attempt: 0, generation: generation)
            return
        }
        // 登录态失效时 seg.so 会退化成匿名只给一小部分弹幕，此时旧接口反而更全
        let expectedCount = Int(videoDetails["Danmaku"] ?? "") ?? 0
        if expectedCount > 800 && collected.count < 300 {
            requestDanmaku(cid: cid, attempt: 0, generation: generation)
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let filtered = normalizeDanmakuItems(collected)
            DispatchQueue.main.async {
                guard generation == self.danmakuLoadState.generation else { return }
                if filtered.isEmpty {
                    self.requestDanmaku(cid: cid, attempt: 0, generation: generation)
                    return
                }
                self.showDanmakus = filtered
                self.RelayoutDanmakus()
            }
        }
    }

    /// 没有 CID 时用 bvid 向 view 接口补查；拿到后写回 videoCID 并直接用这个 CID 拉弹幕，
    /// 不依赖 videoCID 回写后的 onChange 时机
    func resolveVideoCIDIfNeeded(attempt: Int = 0) {
        let bvid = videoBvid
        guard videoCID <= 0, !bvid.isEmpty, resolvingDanmakuCIDBvid != bvid else { return }
        resolvingDanmakuCIDBvid = bvid
        let generation = danmakuLoadState.generation
        let headers: HTTPHeaders = [
            "cookie": "SESSDATA=\(sessdata); buvid3=\(globalBuvid3); buvid4=\(globalBuvid4)",
            "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
        ]
        requestJSON("https://api.bilibili.com/x/web-interface/view?bvid=\(bvid)", headers: headers) { respJson, isSuccess in
            DispatchQueue.main.async {
                if self.resolvingDanmakuCIDBvid == bvid {
                    self.resolvingDanmakuCIDBvid = ""
                }
                guard self.danmakuLoadState.generation == generation,
                      self.videoBvid == bvid,
                      self.videoCID <= 0 else { return }
                guard isSuccess, CheckBApiError(from: respJson) else {
                    if attempt < 2 {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                            guard self.danmakuLoadState.generation == generation,
                                  self.videoCID <= 0 else { return }
                            self.resolveVideoCIDIfNeeded(attempt: attempt + 1)
                        }
                    }
                    return
                }
                let cid = respJson["data"]["pages"][0]["cid"].int64 ?? respJson["data"]["cid"].int64 ?? 0
                guard cid > 0 else { return }
                self.videoCID = cid
                self.startDanmakuRequest(cid: cid)
            }
        }
    }

    /// 旧版 XML 弹幕接口（未登录时的保底路径）：list.so 有时返回 deflate 压缩数据，个别视频还要回退到 comment 域名，失败自动重试
    func requestDanmaku(cid: Int64, attempt: Int, generation: Int) {
        let url = attempt % 2 == 1
            ? "https://comment.bilibili.com/\(cid).xml"
            : "https://api.bilibili.com/x/v1/dm/list.so?oid=\(cid)"
        let headers: HTTPHeaders = [
            "cookie": danmakuCookieValue,
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
            "Referer": "https://www.bilibili.com/"
        ]
        AF.request(url, headers: headers).response { response in
            guard generation == self.danmakuLoadState.generation else { return }
            guard let respData = response.data,
                  let xml = decodeDanmakuXML(respData) else {
                retryDanmakuIfNeeded(cid: cid, attempt: attempt, generation: generation)
                return
            }
            // 几万条弹幕的切分/排序搬到后台，别把主线程按住几秒
            DispatchQueue.global(qos: .userInitiated).async {
                let filtered = parseDanmakus(from: xml)
                DispatchQueue.main.async {
                    // 切了视频就丢掉旧视频的迟到回包
                    guard generation == self.danmakuLoadState.generation else { return }
                    if filtered.isEmpty {
                        retryDanmakuIfNeeded(cid: cid, attempt: attempt, generation: generation)
                        return
                    }
                    showDanmakus = filtered
                    RelayoutDanmakus()
                }
            }
        }
    }

    func retryDanmakuIfNeeded(cid: Int64, attempt: Int, generation: Int) {
        guard attempt < 2 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            guard generation == self.danmakuLoadState.generation else { return }
            requestDanmaku(cid: cid, attempt: attempt + 1, generation: generation)
        }
    }

    func decodeDanmakuXML(_ data: Data) -> String? {
        func xmlText(_ d: Data) -> String? {
            let text = String(decoding: d, as: UTF8.self)
            return text.contains("<d p=\"") ? text : nil
        }
        if let text = xmlText(data) { return text }
        // list.so 经常是裸 deflate（没有 zlib 头），直接按原始 deflate 解
        var payload = data
        if payload.count > 2, payload[0] == 0x1f, payload[1] == 0x8b {
            // gzip：跳过 10 字节头（list.so 不会带额外字段），剩下的是 deflate 流
            payload = payload.subdata(in: 10..<payload.count)
        }
        if let inflated = inflateRawDeflate(payload), let text = xmlText(inflated) {
            return text
        }
        // 兼容带 zlib 头的 deflate
        if data.count > 2, data[0] == 0x78 {
            if let inflated = inflateRawDeflate(data.subdata(in: 2..<data.count)), let text = xmlText(inflated) {
                return text
            }
        }
        return nil
    }

    func parseDanmakus(from danmakus: String) -> [[String: String]] {
        var items = [[String: String]]()
        let sourceParts = danmakus.split(separator: "</source>")
        if sourceParts.count > 1 {
            let danmakuOnly = sourceParts[1].split(separator: "</i>")[0]
            for singleDanmaku in danmakuOnly.split(separator: "</d>") {
                // 取出 <d p="a,b,c,d,e,f,hash"> 里的参数串
                guard let pRange = singleDanmaku.range(of: "p=\"") else { continue }
                let afterP = singleDanmaku[pRange.upperBound...]
                guard let quoteIndex = afterP.firstIndex(of: "\"") else { continue }
                let spdP = afterP[..<quoteIndex].split(separator: ",")
                guard spdP.count >= 6 else { continue }
                let textParts = singleDanmaku.split(separator: "\">")
                // 单条格式异常就跳过它，别把后面整批弹幕一起丢掉
                guard textParts.count >= 2 else { continue }
                let rawText = String(textParts[1].split(separator: "</d>")[0])
                let danmakuText = rawText
                    .replacingOccurrences(of: "&amp;", with: "&")
                    .replacingOccurrences(of: "&lt;", with: "<")
                    .replacingOccurrences(of: "&gt;", with: ">")
                    .replacingOccurrences(of: "&quot;", with: "\"")
                    .replacingOccurrences(of: "&#39;", with: "'")
                if spdP[5] == "0" {
                    items.append(["Appear": String(spdP[0]), "Type": String(spdP[1]), "Size": String(spdP[2]), "Color": String(spdP[3]), "Text": danmakuText])
                }
            }
        }
        return normalizeDanmakuItems(items)
    }

    #if !os(watchOS)
    func willBeginFullScreen(_ playerViewController: AVPlayerViewController, _ coordinator: UIViewControllerTransitionCoordinator) {
        willBeginFullScreenPresentation = true
    }
    func willEndFullScreen(_ playerViewController: AVPlayerViewController, _ coordinator: UIViewControllerTransitionCoordinator) {
        
    }
    
    struct StrokeText: View {
        let text: String
        let width: CGFloat
        let color: Color

        var body: some View {
            ZStack {
                ZStack {
                    Text(text).offset(x: width, y: width)
                    Text(text).offset(x: -width, y: -width)
                    Text(text).offset(x: -width, y: width)
                    Text(text).offset(x: width, y: -width)
                }
                .foregroundColor(color)
                Text(text)
            }
        }
    }
    #endif
}

/// 统一排序、去重并按时间轴均匀抽样：XML 与 protobuf 分段两条路径共用
private func normalizeDanmakuItems(_ items: [[String: String]]) -> [[String: String]] {
    var sorted = items
    sorted.sort { (Double($0["Appear"] ?? "0") ?? 0) < (Double($1["Appear"] ?? "0") ?? 0) }
    // 一次遍历完成原来的两轮去重：0.08 秒内过密、同类型顶部/底部 5 秒内只留一条
    var filtered = [[String: String]]()
    filtered.reserveCapacity(sorted.count)
    var lastAppear = -Double.greatestFiniteMagnitude
    var lastTopAppear = -Double.greatestFiniteMagnitude
    var lastBottomAppear = -Double.greatestFiniteMagnitude
    for item in sorted {
        let appear = Double(item["Appear"] ?? "0") ?? 0
        if appear - lastAppear < 0.08 { continue }
        let type = item["Type"] ?? "1"
        if type == "5" {
            if appear - lastTopAppear < 5 { continue }
            lastTopAppear = appear
        } else if type == "4" {
            if appear - lastBottomAppear < 5 { continue }
            lastBottomAppear = appear
        }
        lastAppear = appear
        filtered.append(item)
    }
    // 以前手表端随机只留 200 条，长视频/弹幕多的视频会只剩零零几条。
    // 放宽到 2000，并按时间轴均匀抽样而不是随机丢，保证整段都有弹幕
    let limit = 2000
    if filtered.count > limit {
        let step = Double(filtered.count) / Double(limit)
        var sampled = [[String: String]]()
        sampled.reserveCapacity(limit)
        for i in 0..<limit {
            let index = Swift.min(filtered.count - 1, Int(Double(i) * step))
            sampled.append(filtered[index])
        }
        filtered = sampled
    }
    return filtered
}

/// 读取 protobuf 的 varint
private func readDanmakuProtoVarint(_ bytes: [UInt8], _ index: inout Int, _ limit: Int) -> UInt64? {
    var result: UInt64 = 0
    var shift: UInt64 = 0
    while index < limit {
        let byte = bytes[index]
        index += 1
        if shift >= 64 { return nil }
        result |= UInt64(byte & 0x7F) << shift
        if (byte & 0x80) == 0 { return result }
        shift += 7
    }
    return nil
}

/// seg.so 在客户端带 Accept-Encoding 时可能返回 gzip / zlib 压缩的 protobuf
private func decodeDanmakuBinaryPayload(_ data: Data) -> Data? {
    if data.count > 2, data[0] == 0x1f, data[1] == 0x8b {
        return inflateRawDeflate(data.subdata(in: 10..<data.count))
    }
    if data.count > 2, data[0] == 0x78 {
        return inflateRawDeflate(data.subdata(in: 2..<data.count))
    }
    return data
}

/// 解析 seg.so 返回的 DmSegMobileReply（顶层 field 1 为 DanmakuElem，progress 为毫秒）
private func parseDanmakuProtoSegment(_ rawData: Data) -> [[String: String]]? {
    guard let data = decodeDanmakuBinaryPayload(rawData) else { return nil }
    let bytes = [UInt8](data)
    let limit = bytes.count
    var index = 0
    var items = [[String: String]]()
    while index < limit {
        guard let key = readDanmakuProtoVarint(bytes, &index, limit) else { return nil }
        let fieldNumber = key >> 3
        let wireType = key & 0x7
        switch wireType {
        case 0:
            guard readDanmakuProtoVarint(bytes, &index, limit) != nil else { return nil }
        case 1:
            guard index + 8 <= limit else { return nil }
            index += 8
        case 2:
            guard let lengthValue = readDanmakuProtoVarint(bytes, &index, limit),
                  lengthValue <= UInt64(limit - index) else { return nil }
            let end = index + Int(lengthValue)
            if fieldNumber == 1, let item = parseDanmakuProtoElem(bytes, index, end) {
                items.append(item)
            }
            index = end
        case 5:
            guard index + 4 <= limit else { return nil }
            index += 4
        default:
            return nil
        }
    }
    return items
}

private func parseDanmakuProtoElem(_ bytes: [UInt8], _ start: Int, _ end: Int) -> [String: String]? {
    var index = start
    var progress: UInt64 = 0
    var mode: UInt64 = 1
    var fontSize: UInt64 = 25
    var color: UInt64 = 0xFFFFFF
    var pool: UInt64 = 0
    var text = ""
    while index < end {
        guard let key = readDanmakuProtoVarint(bytes, &index, end) else { return nil }
        let fieldNumber = key >> 3
        let wireType = key & 0x7
        switch wireType {
        case 0:
            guard let value = readDanmakuProtoVarint(bytes, &index, end) else { return nil }
            switch fieldNumber {
            case 2: progress = value
            case 3: mode = value
            case 4: fontSize = value
            case 5: color = value
            case 11: pool = value
            default: break
            }
        case 1:
            guard index + 8 <= end else { return nil }
            index += 8
        case 2:
            guard let lengthValue = readDanmakuProtoVarint(bytes, &index, end),
                  lengthValue <= UInt64(end - index) else { return nil }
            let textEnd = index + Int(lengthValue)
            if fieldNumber == 7 {
                text = String(decoding: bytes[index..<textEnd], as: UTF8.self)
            }
            index = textEnd
        case 5:
            guard index + 4 <= end else { return nil }
            index += 4
        default:
            return nil
        }
    }
    // pool=0 是普通弹幕；字幕池/特殊池不显示
    guard pool == 0, !text.isEmpty else { return nil }
    return [
        "Appear": String(Double(progress) / 1000.0),
        "Type": String(mode),
        "Size": String(fontSize),
        "Color": String(color),
        "Text": text
    ]
}

/// 解裸 deflate 流（list.so 的 content-encoding: deflate 返回的是没有 zlib 头的数据）
private func inflateRawDeflate(_ data: Data) -> Data? {
    guard !data.isEmpty else { return nil }
    let streamPtr = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
    defer { streamPtr.deallocate() }
    guard compression_stream_init(streamPtr, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
        return nil
    }
    defer { compression_stream_destroy(streamPtr) }
    let chunkSize = 64 * 1024
    let dstBuf = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
    defer { dstBuf.deallocate() }
    return data.withUnsafeBytes { rawBuffer -> Data? in
        guard let srcBase = rawBuffer.bindMemory(to: UInt8.self).baseAddress else { return nil }
        streamPtr.pointee.src_ptr = srcBase
        streamPtr.pointee.src_size = data.count
        var output = Data()
        while true {
            streamPtr.pointee.dst_ptr = dstBuf
            streamPtr.pointee.dst_size = chunkSize
            let status = compression_stream_process(streamPtr, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
            let produced = chunkSize - streamPtr.pointee.dst_size
            if produced > 0 {
                output.append(dstBuf, count: produced)
            }
            if status == COMPRESSION_STATUS_END {
                return output
            }
            if status == COMPRESSION_STATUS_ERROR {
                return nil
            }
            if produced == 0 && streamPtr.pointee.src_size == 0 {
                return output
            }
        }
    }
}

#if os(watchOS)
extension View {
    @ViewBuilder
    func touchZoomable() -> some View {
        ZoomableRepresent(sourceView: self)
    }
    
    @ViewBuilder
    func withTouchZoomGesture(onTap: (() -> Void)? = nil, onPositionChange: @escaping (CGPoint) -> Void, onScaleChange: @escaping (CGFloat) -> Void, onDoubleTap: ((CGPoint) -> Void)? = nil, onLongPressBegan: ((CGPoint) -> Void)? = nil, onLongPressEnded: (() -> Void)? = nil) -> some View {
        ZoomableRepresent(sourceView: self, onPositionChange: onPositionChange, onScaleChange: onScaleChange, onTap: onTap, onDoubleTap: onDoubleTap, onLongPressBegan: onLongPressBegan, onLongPressEnded: onLongPressEnded)
    }
}

private struct ZoomableRepresent<T>: _UIViewControllerRepresentable where T: View {
    let sourceView: T
    var onPositionChange: ((CGPoint) -> Void)?
    var onScaleChange: ((CGFloat) -> Void)?
    /// seekTapViaUIKit：轻触识别器挂在这一层，外面 SwiftUI 的手势穿不进来
    var onTap: (() -> Void)?
    /// 双击：左/右半边 → 快退/快进 10 秒（回调归一化坐标）
    var onDoubleTap: ((CGPoint) -> Void)?
    /// 长按右半边：开始 2 倍速 / 松手恢复（回调归一化坐标）
    var onLongPressBegan: ((CGPoint) -> Void)?
    var onLongPressEnded: (() -> Void)?
    
    func makeUIViewController(context: Context) -> some NSObject {
        let hostingSource = Dynamic(_makeUIHostingController(AnyView(sourceView)))
        hostingSource.view.userInteractionEnabled = true
        // 手势/落点换算都用这个宿主 view 当参照，不用再另建一个
        context.coordinator.referenceView = hostingSource.view.asObject
        
        let panGesture = Dynamic.UIPanGestureRecognizer.initWithTarget(context.coordinator, action: #selector(Coordinator.handlePanGesture(_:)))
        panGesture.delegate = context.coordinator
        panGesture.cancelsTouchesInView = false
        hostingSource.view.addGestureRecognizer(panGesture)
        
        let pinchGesture = Dynamic.UIPinchGestureRecognizer.initWithTarget(context.coordinator, action: #selector(Coordinator.handlePinchGesture(_:)))
        pinchGesture.delegate = context.coordinator
        pinchGesture.cancelsTouchesInView = false
        hostingSource.view.addGestureRecognizer(pinchGesture)
        
        // seekTapViaUIKit：轻触 = 系统控制条「点开 / 点收」。不吞触摸、允许同时识别，
        // 系统自己的点按照旧走
        let tapGesture = Dynamic.UITapGestureRecognizer.initWithTarget(context.coordinator, action: #selector(Coordinator.handleTapGesture(_:)))
        tapGesture.delegate = context.coordinator
        tapGesture.cancelsTouchesInView = false
        hostingSource.view.addGestureRecognizer(tapGesture)
        
        // 双击：10 秒键的替代。挂在 UIKit 层是因为系统播放器把上面那层 SwiftUI 手势挡住了
        let doubleTapGesture = Dynamic.UITapGestureRecognizer.initWithTarget(context.coordinator, action: #selector(Coordinator.handleDoubleTapGesture(_:)))
        doubleTapGesture.delegate = context.coordinator
        doubleTapGesture.cancelsTouchesInView = false
        doubleTapGesture.numberOfTapsRequired = 2
        hostingSource.view.addGestureRecognizer(doubleTapGesture)

        // 长按右半边：2 倍速快进，松手恢复（参考抖音长按快进）
        let longPressGesture = Dynamic.UILongPressGestureRecognizer.initWithTarget(context.coordinator, action: #selector(Coordinator.handleLongPressGesture(_:)))
        longPressGesture.delegate = context.coordinator
        longPressGesture.cancelsTouchesInView = false
        longPressGesture.minimumPressDuration = 0.5
        longPressGesture.allowableMovement = 30
        hostingSource.view.addGestureRecognizer(longPressGesture)
        
        return hostingSource.asObject!
    }
    func updateUIViewController(_ uiViewController: UIViewControllerType, context: Context) {
        context.coordinator.onPositionChange = onPositionChange
        context.coordinator.onScaleChange = onScaleChange
        context.coordinator.onTap = onTap
        context.coordinator.onDoubleTap = onDoubleTap
        context.coordinator.onLongPressBegan = onLongPressBegan
        context.coordinator.onLongPressEnded = onLongPressEnded
    }
    
    func makeCoordinator() -> Coordinator {
        // 以前这里为了拿一个「坐标系参照 view」，又建了一份 UIHostingController(rootView: sourceView)，
        // 等于把整个播放页（含 VideoPlayer / AVPlayerViewController）在后台再搭一遍，
        // 快进快退时那一份也跟着刷新 → 多一路播放管线 → 同一个音频播两遍。
        // 现在不再另建任何东西：宿主 view 在 makeUIViewController 里交给 Coordinator
        // （watchOS 连 UIView 这个类型都不给用，所以只能用 asObject 拿到的现成对象）
        Coordinator(onPositionChange: onPositionChange, onScaleChange: onScaleChange, onTap: onTap, onDoubleTap: onDoubleTap, onLongPressBegan: onLongPressBegan, onLongPressEnded: onLongPressEnded)
    }
    
    @objcMembers
    final class Coordinator: NSObject {
        /// 宿主 view：手势位移清零 / 落点换算的参照（由 makeUIViewController 注入）
        var referenceView: NSObject?
        /// 系统双击（切 填充/适应）是否已经关过
        private var didDropSystemDoubleTap = false
        var onPositionChange: ((CGPoint) -> Void)?
        var onScaleChange: ((CGFloat) -> Void)?
        var onTap: (() -> Void)?
        var onDoubleTap: ((CGPoint) -> Void)?
        var onLongPressBegan: ((CGPoint) -> Void)?
        var onLongPressEnded: (() -> Void)?
        
        init(onPositionChange: ((CGPoint) -> Void)? = nil, onScaleChange: ((CGFloat) -> Void)? = nil, onTap: (() -> Void)? = nil, onDoubleTap: ((CGPoint) -> Void)? = nil, onLongPressBegan: ((CGPoint) -> Void)? = nil, onLongPressEnded: (() -> Void)? = nil) {
            self.onPositionChange = onPositionChange
            self.onScaleChange = onScaleChange
            self.onTap = onTap
            self.onDoubleTap = onDoubleTap
            self.onLongPressBegan = onLongPressBegan
            self.onLongPressEnded = onLongPressEnded
        }
        
        /// seekTapViaUIKit：轻触回调（系统控制条点开/点收同一套）
        func handleTapGesture(_ tapGesture: NSObject) {
            onTap?()
        }
        
        /// 双击：把落点（窗口坐标归一化后的点）交给上层判断左右外侧区域
        func handleDoubleTapGesture(_ doubleTapGesture: NSObject) {
            guard let onDoubleTap, let referenceView else { return }
            let gesture = Dynamic(doubleTapGesture)
            // 按窗口（物理屏幕）坐标归一化到 0...1：快进快退区域固定是屏幕左右外侧的竖向长条，
            // 不能按旋转后的宿主 view 宽高算，否则全屏会跟着画面转成上下分半
            let window = referenceView.value(forKey: "window") as? NSObject
            let reference = window ?? referenceView
            guard let location = gesture.locationInView(reference).asCGPoint else { return }
            let bounds = (reference.value(forKey: "bounds") as? NSValue)?.cgRectValue ?? .zero
            guard bounds.width > 0, bounds.height > 0 else { return }
            let normalized = CGPoint(x: location.x / bounds.width, y: location.y / bounds.height)
            if !didDropSystemDoubleTap {
                // 系统播放器自带「双击切换 填充/适应」（看着就是画面被放大），和我们抢同一下。
                // 第一次双击时把它关掉；我们的识别器保留，单击（开关控制条）和控件都不动
                didDropSystemDoubleTap = true
                Self.dropSystemDoubleTapGestures(in: referenceView, keeping: doubleTapGesture)
                // 万一这一下已经被它当成缩放，先把画面按回原比例
                onScaleChange?(1.0)
            }
            onDoubleTap(normalized)
        }
        
        /// 长按：只把落点交给上层判断右侧区域；松手/取消/失败都要恢复倍速
        func handleLongPressGesture(_ longPressGesture: NSObject) {
            let gesture = Dynamic(longPressGesture)
            if gesture.state == 1 {
                guard let onLongPressBegan, let referenceView else { return }
                // 与双击一致，按窗口（物理屏幕）坐标归一化，全屏旋转后仍按物理屏幕右侧判定
                let window = referenceView.value(forKey: "window") as? NSObject
                let reference = window ?? referenceView
                guard let location = gesture.locationInView(reference).asCGPoint else { return }
                let bounds = (reference.value(forKey: "bounds") as? NSValue)?.cgRectValue ?? .zero
                guard bounds.width > 0, bounds.height > 0 else { return }
                onLongPressBegan(CGPoint(x: location.x / bounds.width, y: location.y / bounds.height))
            } else if gesture.state == 3 || gesture.state == 4 || gesture.state == 5 {
                onLongPressEnded?()
            }
        }

        /// 只关「双击类」识别器：numberOfTapsRequired >= 2。遍历走 KVC，
        /// 因为 watchOS 不给 UIView 这个类型，也不该为了关个手势把整个 UIKit 名字写出来
        static func dropSystemDoubleTapGestures(in view: NSObject, keeping ourGesture: NSObject, depth: Int = 0) {
            guard depth < 16 else { return }
            if view.responds(to: NSSelectorFromString("gestureRecognizers")),
               let recognizers = view.value(forKey: "gestureRecognizers") as? [NSObject] {
                for recognizer in recognizers where recognizer !== ourGesture {
                    guard recognizer.responds(to: NSSelectorFromString("numberOfTapsRequired")),
                          recognizer.responds(to: NSSelectorFromString("setEnabled:")) else { continue }
                    let taps = (recognizer.value(forKey: "numberOfTapsRequired") as? Int) ?? 0
                    if taps >= 2 {
                        recognizer.setValue(false, forKey: "enabled")
                    }
                }
            }
            if view.responds(to: NSSelectorFromString("subviews")),
               let subviews = view.value(forKey: "subviews") as? [NSObject] {
                for subview in subviews {
                    dropSystemDoubleTapGestures(in: subview, keeping: ourGesture, depth: depth + 1)
                }
            }
        }
        
        func handlePanGesture(_ panGesture: NSObject) {
            let panGesture = Dynamic(panGesture)
            guard let superview = panGesture.view.superview.asObject,
                  let translation = panGesture.translationInView(superview).asCGPoint else { return }
            if let onPositionChange {
                onPositionChange(translation)
                if let referenceView { panGesture.setTranslation(CGPoint.zero, inView: referenceView) }
            } else {
                if panGesture.state == 1 || panGesture.state == 2 {
                    guard let centerPoint = panGesture.view.center.asCGPoint else { return }
                    panGesture.view.center = CGPoint(x: centerPoint.x + translation.x, y: centerPoint.y + translation.y)
                    if let referenceView { panGesture.setTranslation(CGPoint.zero, inView: referenceView) }
                }
            }
        }
        func handlePinchGesture(_ pinchGesture: NSObject) {
            let pinchGesture = Dynamic(pinchGesture)
            // 松手 / 取消：回弹到原始比例，避免画面卡在放大状态
            if pinchGesture.state == 3 || pinchGesture.state == 4 {
                if let onScaleChange {
                    onScaleChange(1.0)
                } else {
                    pinchGesture.view.transform = CGAffineTransform(scaleX: 1.0, y: 1.0)
                }
                return
            }
            if pinchGesture.state == 1 || pinchGesture.state == 2 {
                var scale: CGFloat = 1.0
                #if !targetEnvironment(simulator)
                if let f = pinchGesture.scale.asFloat {
                    scale = CGFloat(f)
                } else if let d = pinchGesture.scale.asDouble {
                    scale = CGFloat(d)
                }
                #else
                if let d = pinchGesture.scale.asDouble {
                    scale = CGFloat(d)
                } else if let f = pinchGesture.scale.asFloat {
                    scale = CGFloat(f)
                }
                #endif
                guard scale.isFinite, scale > 0 else { return }
                if let onScaleChange {
                    onScaleChange(scale)
                } else {
                    pinchGesture.view.transform = CGAffineTransform(scaleX: scale, y: scale)
                }
            }
        }
        
        func gestureRecognizer(
            _ gestureRecognizer: Any,
            shouldRecognizeSimultaneouslyWithGestureRecognizer otherGestureRecognizer: Any
        ) -> Bool {
            true
        }
    }
}

/// 只安装双击快进/快退的 UIKit 识别器，不包住被监听的视频视图。
/// 离线播放器必须保持裸 VideoPlayer 才能铺满整屏，不能被 UIHostingController 包起来；
/// 识别器挂到窗口上（不抢系统播放控件的触摸），落点按窗口（物理屏幕）坐标归一化，
/// 与在线页 ZoomableRepresent 的统一按物理屏幕左右外侧 1/4 竖向长条判定。
struct WatchSkipDoubleTapInstaller: _UIViewControllerRepresentable {
    var isActive: Bool
    var onDoubleTap: (CGPoint) -> Void
    var onLongPressBegan: ((CGPoint) -> Void)? = nil
    var onLongPressEnded: (() -> Void)? = nil

    func makeUIViewController(context: Context) -> some NSObject {
        let host = Dynamic(_makeUIHostingController(AnyView(Color.clear)))
        host.view.userInteractionEnabled = false
        context.coordinator.referenceView = host.view.asObject
        context.coordinator.onDoubleTap = onDoubleTap
        context.coordinator.onLongPressBegan = onLongPressBegan
        context.coordinator.onLongPressEnded = onLongPressEnded
        context.coordinator.isActive = isActive
        context.coordinator.installIfNeeded()
        return host.asObject!
    }

    func updateUIViewController(_ uiViewController: UIViewControllerType, context: Context) {
        context.coordinator.onDoubleTap = onDoubleTap
        context.coordinator.onLongPressBegan = onLongPressBegan
        context.coordinator.onLongPressEnded = onLongPressEnded
        context.coordinator.setActive(isActive)
        context.coordinator.installIfNeeded()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onDoubleTap: onDoubleTap, onLongPressBegan: onLongPressBegan, onLongPressEnded: onLongPressEnded, isActive: isActive)
    }

    @objcMembers
    final class Coordinator: NSObject {
        var referenceView: NSObject?
        var onDoubleTap: ((CGPoint) -> Void)?
        var onLongPressBegan: ((CGPoint) -> Void)?
        var onLongPressEnded: (() -> Void)?
        var isActive: Bool
        private var doubleTapGesture: Dynamic?
        private var longPressGesture: Dynamic?
        private var gestureOwner: NSObject?
        private var didDropSystemDoubleTap = false
        private var installAttempts = 0

        init(onDoubleTap: @escaping (CGPoint) -> Void, onLongPressBegan: ((CGPoint) -> Void)? = nil, onLongPressEnded: (() -> Void)? = nil, isActive: Bool) {
            self.onDoubleTap = onDoubleTap
            self.onLongPressBegan = onLongPressBegan
            self.onLongPressEnded = onLongPressEnded
            self.isActive = isActive
        }

        deinit {
            guard let owner = gestureOwner else { return }
            if let gesture = doubleTapGesture {
                Dynamic(owner).removeGestureRecognizer(gesture)
            }
            if let gesture = longPressGesture {
                Dynamic(owner).removeGestureRecognizer(gesture)
            }
        }

        func installIfNeeded() {
            guard doubleTapGesture == nil, let referenceView else { return }
            guard let window = referenceView.value(forKey: "window") as? NSObject else {
                guard installAttempts < 50 else { return }
                installAttempts += 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                    self?.installIfNeeded()
                }
                return
            }
            let gesture = Dynamic.UITapGestureRecognizer.initWithTarget(self, action: #selector(handleDoubleTapGesture(_:)))
            gesture.delegate = self
            gesture.cancelsTouchesInView = false
            gesture.numberOfTapsRequired = 2
            Dynamic(window).addGestureRecognizer(gesture)
            doubleTapGesture = gesture
            gestureOwner = window
            gesture.isEnabled = isActive

            // 长按右侧 1/4 竖向区域：2 倍速快进，松手恢复
            let longPress = Dynamic.UILongPressGestureRecognizer.initWithTarget(self, action: #selector(handleLongPressGesture(_:)))
            longPress.delegate = self
            longPress.cancelsTouchesInView = false
            longPress.minimumPressDuration = 0.5
            longPress.allowableMovement = 30
            Dynamic(window).addGestureRecognizer(longPress)
            longPressGesture = longPress
            longPress.isEnabled = isActive
            // 先主动关一次系统播放器的双击缩放，避免第一次双击时系统缩放和跳转抢同一下；
            // 播放器视图稍后才挂到窗口上，留一点时间再遍历一次
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, let owner = self.gestureOwner,
                      let ownGesture = self.doubleTapGesture?.asObject else { return }
                Self.dropSystemDoubleTapGestures(in: owner, keeping: ownGesture, depth: 0)
            }
        }

        func setActive(_ active: Bool) {
            isActive = active
            doubleTapGesture?.isEnabled = active
            longPressGesture?.isEnabled = active
        }

        func handleDoubleTapGesture(_ doubleTapGesture: NSObject) {
            guard isActive, let onDoubleTap, let referenceView else { return }
            let gesture = Dynamic(doubleTapGesture)
            // 按窗口（物理屏幕）坐标归一化到 0...1：快进快退区域固定是屏幕左右外侧的竖向长条，
            // 不能按旋转后的安装器视图宽高算，否则全屏会跟着画面转成上下分半
            let window = referenceView.value(forKey: "window") as? NSObject
            let reference = window ?? referenceView
            guard let location = gesture.locationInView(reference).asCGPoint else { return }
            let bounds = (reference.value(forKey: "bounds") as? NSValue)?.cgRectValue ?? .zero
            guard bounds.width > 0, bounds.height > 0 else { return }
            let normalized = CGPoint(x: location.x / bounds.width, y: location.y / bounds.height)
            if !didDropSystemDoubleTap {
                // 和在线页一致：首次双击关掉系统播放器的「双击切填充/适应」，
                // 否则系统缩放会和快进快退抢同一下
                didDropSystemDoubleTap = true
                if let gestureOwner {
                    Self.dropSystemDoubleTapGestures(in: gestureOwner, keeping: doubleTapGesture, depth: 0)
                }
            }
            onDoubleTap(normalized)
        }

        /// 长按：按窗口（物理屏幕）坐标归一化，只认右侧 1/4 区域；松手/取消/失败恢复倍速
        func handleLongPressGesture(_ longPressGesture: NSObject) {
            let gesture = Dynamic(longPressGesture)
            if gesture.state == 1 {
                guard isActive, let onLongPressBegan, let referenceView else { return }
                let window = referenceView.value(forKey: "window") as? NSObject
                let reference = window ?? referenceView
                guard let location = gesture.locationInView(reference).asCGPoint else { return }
                let bounds = (reference.value(forKey: "bounds") as? NSValue)?.cgRectValue ?? .zero
                guard bounds.width > 0, bounds.height > 0 else { return }
                onLongPressBegan(CGPoint(x: location.x / bounds.width, y: location.y / bounds.height))
            } else if gesture.state == 3 || gesture.state == 4 || gesture.state == 5 {
                onLongPressEnded?()
            }
        }

        /// 只关「双击类」识别器（numberOfTapsRequired >= 2），遍历走 KVC；
        /// 与在线页 ZoomableRepresent 的实现一致，深度放宽以覆盖从窗口到播放器内部。
        static func dropSystemDoubleTapGestures(in view: NSObject, keeping ourGesture: NSObject, depth: Int) {
            guard depth < 24 else { return }
            if view.responds(to: NSSelectorFromString("gestureRecognizers")),
               let recognizers = view.value(forKey: "gestureRecognizers") as? [NSObject] {
                for recognizer in recognizers where recognizer !== ourGesture {
                    guard recognizer.responds(to: NSSelectorFromString("numberOfTapsRequired")),
                          recognizer.responds(to: NSSelectorFromString("setEnabled:")) else { continue }
                    let taps = (recognizer.value(forKey: "numberOfTapsRequired") as? Int) ?? 0
                    if taps >= 2 {
                        recognizer.setValue(false, forKey: "enabled")
                    }
                }
            }
            if view.responds(to: NSSelectorFromString("subviews")),
               let subviews = view.value(forKey: "subviews") as? [NSObject] {
                for subview in subviews {
                    dropSystemDoubleTapGestures(in: subview, keeping: ourGesture, depth: depth + 1)
                }
            }
        }

        func gestureRecognizer(
            _ gestureRecognizer: Any,
            shouldRecognizeSimultaneouslyWithGestureRecognizer otherGestureRecognizer: Any
        ) -> Bool {
            true
        }
    }
}
#endif

extension VideoPlayerView {
    /// 续播定位的容差：零容差要精确落到那一帧，手表上必须等对应关键帧数据到本地，
    /// 有续播进度时起播就被这一步挡在后面（体感就是「比原来慢」）。
    /// 给半秒容差：落在附近的帧上，画面看不出差别，起播却不用等精确定位
    static let resumeSeekTolerance = CMTime(seconds: 0.5, preferredTimescale: 600)
}

extension AVPlayer {
    /// 换播放器后把旧的那台彻底停掉：只 pause 的话，手表上偶尔还会有残留音频输出，
    /// 两路一起响就是「同一个视频的音频播了两遍」
    func stopAndDetach() {
        rate = 0
        pause()
        replaceCurrentItem(with: nil)
    }
}

extension AVPlayer {
    /// 起播用这个，别用 play()：play() 会一直等到「攒够缓冲、预计能连续播」才真的出画面，
    /// 手表上这一步常常白等好几秒（用户体感就是「十几秒才加载出来」）。
    /// playImmediately 一有首段数据就出画面，之后的缓冲抖动仍交给
    /// automaticallyWaitsToMinimizeStalling（出画面后我们已经是 true）自己压。
    func startPlaybackNow(rate playbackRate: Double) {
        let rate = playbackRate > 0.05 ? Float(playbackRate) : 1.0
        playImmediately(atRate: rate)
    }
}

extension AVPlayerItem {
    /// 资源里若被同时启用多条音轨（多音轨母版 / 跳转后系统重新选轨），声音会叠成两份。
    /// 这里只留第一条，其余全关；单音轨资源上等于什么也没做。
    func keepSingleAudioTrack() {
        let audioTracks = tracks.filter { $0.assetTrack?.mediaType == .audio }
        guard audioTracks.count > 1 else { return }
        for (index, track) in audioTracks.enumerated() where index > 0 {
            track.isEnabled = false
        }
    }
}

// Extensions for periodicTimePublisher
extension AVPlayer {
    func periodicTimePublisher(forInterval interval: CMTime = CMTime(seconds: 0.5,
                                                                     preferredTimescale: CMTimeScale(NSEC_PER_SEC))) -> AnyPublisher<CMTime, Never> {
        Publisher(self, forInterval: interval)
            .eraseToAnyPublisher()
    }
}
fileprivate extension AVPlayer {
    private struct Publisher: Combine.Publisher {
        typealias Output = CMTime
        typealias Failure = Never
        
        var player: AVPlayer
        var interval: CMTime
        
        init(_ player: AVPlayer, forInterval interval: CMTime) {
            self.player = player
            self.interval = interval
        }
        
        func receive<S>(subscriber: S) where S: Subscriber, Publisher.Failure == S.Failure, Publisher.Output == S.Input {
            let subscription = CMTime.Subscription(subscriber: subscriber, player: player, forInterval: interval)
            subscriber.receive(subscription: subscription)
        }
    }
}
fileprivate extension CMTime {
    final class Subscription<SubscriberType: Subscriber>: Combine.Subscription where SubscriberType.Input == CMTime, SubscriberType.Failure == Never {
        var player: AVPlayer?
        var observer: Any?
        
        init(subscriber: SubscriberType, player: AVPlayer, forInterval interval: CMTime) {
            self.player = player
            observer = player.addPeriodicTimeObserver(forInterval: interval, queue: nil) { time in
                _ = subscriber.receive(time)
            }
        }
        
        func request(_ demand: Subscribers.Demand) {
            // We do nothing here as we only want to send events when they occur.
            // See, for more info: https://developer.apple.com/documentation/combine/subscribers/demand
        }
        
        func cancel() {
            if let observer = observer {
                player?.removeTimeObserver(observer)
            }
            observer = nil
            player = nil
        }
    }
}


/// 一条排好版的弹幕：位置 = danmakuOffset 的线性函数，速度和轨道都预计算好
struct DanmakuRenderItem: Identifiable {
    let id: Int
    let text: String
    let color: Int
    let type: Int
    let appear: Double
    var lane: Int
    let speed: Double
    let width: CGFloat
    
    var isRolling: Bool {
        type == 1 || type == 2 || type == 3
    }
    
    var isTop: Bool {
        type == 5
    }
    
    var isBottom: Bool {
        type == 4
    }
    
    func isVisible(at now: Double, screenWidth: CGFloat) -> Bool {
        guard now >= appear else {
            return false
        }
        if isRolling {
            return (now - appear) * speed < Double(screenWidth + width)
        }
        return now <= appear + 5
    }
    
    func xCenter(at now: Double, screenWidth: CGFloat) -> CGFloat {
        if isRolling {
            return screenWidth + width / 2 - CGFloat((now - appear) * speed)
        }
        return screenWidth / 2
    }
}

//===----------------------------------------------------------------------===//
// 播放引擎（watchOS 播放管线重写）
//
// 旧管线是「一堆补丁互相抢」：看门狗、起播重连、缓冲监管、失败降档、回切画质，
// 每一处都会自己去 play/pause/换 item。结果是
//   · 出画后被自己掐停 → 加载出来过 0.几秒又变黑；
//   · 卡死后 8 秒又拿同一条死地址重挂 item → 灰屏卡死，怎么重播都打不开；
//   · 起播被一次零容差 seek 挡在后面 → 比初版还慢。
//
// 现在只留这一条状态机，规则写死在这里，别处不再自己动播放器：
//   1. 一台 AVPlayer 走到底，换地址只换 item（换 player 必黑、必多一路音频）；
//   2. 判定只看一件事——播放时间有没有往前走。用户在暂停（.paused）一律不碰；
//   3. 没往前走：1 秒催一次「把已有数据播出去」（一段停顿最多 4 次），
//      6 秒还没动就判定这条连接没救 → 向上一层要一份新地址（不在死地址上原地重挂）；
//   4. 要来的地址和旧的完全一样，说明上层拿不到新地址：最多重挂 2 次，仍不行就
//      明确报错并给出「重试」，绝不无限循环在一条死链上；
//   5. 出画后不做任何主动重建，避免二次黑屏。
//===----------------------------------------------------------------------===//

/// 播放引擎的状态
enum WatchPlaybackPhase: Equatable {
    case idle       // 还没挂 item
    case loading    // item 已挂，等首帧
    case playing    // 出画且在往前走
    case stalled    // 在等数据，还没到判定卡死的时限
    case resolving  // 正在向上层要一份新地址
    case failed(String)
}

/// 整条播放管线：起播 → 出画 → 卡死恢复 → 换地址 → 明确报错
final class WatchPlaybackEngine: ObservableObject, @unchecked Sendable {
    /// 整个生命周期只有这一台播放器
    let player = AVPlayer()

    @Published private(set) var phase: WatchPlaybackPhase = .idle
    /// 出过画没有：出画后恢复要更保守（出画后重建 item 必黑一段）
    @Published private(set) var hasEverPlayed = false

    /// 向上层要一份新地址；上层解析完（哪怕是同一条字符串）都要回调 deliverFreshLink
    var onNeedFreshLink: (() -> Void)?
    /// 一份地址最多换几次
    var maxRelinkAttempts = 3
    /// 当前倍速
    var playbackRate: Double = 1.0

    private var currentURL: URL?
    private var resumeTime: Double = 0
    private var monitor: Task<Void, Never>?
    private var pendingSeekToken: UUID?
    private var strippedAudio = false
    private var lastProgress: Double = -1
    private var stallSeconds: Double = 0
    private var forcePlays = 0
    private var relinkAttempts = 0
    private var awaitingSince: Date?
    /// 上层拿回来的还是同一条地址时，允许重挂 item 的次数（换一条新连接）
    private var sameLinkRebuilds = 0
    /// 已经缓冲到的位置：缓冲在长就说明数据还在来，不能算卡死
    private var lastBufferedEnd: Double = 0
    /// 最近一次投递的地址：onChange 与 resolveToken 会把同一份地址送两遍，只认第一遍
    private var lastDeliveredLink = ""
    private var lastDeliveredAt = Date.distantPast
    /// 失败之后还允许「最后一次」向上层要地址：清掉预取缓存再解析一次，
    /// 这样用户什么都不做也可能自愈，而不是卡在灰屏上
    private var usedFinalGrace = false
    /// 用户自己按的暂停（.playing → .paused 那次转换）：这种暂停一律不碰
    private var userPaused = false
    /// 刚在 readyToPlay 掐过音轨：这一下系统可能把播放卡回暂停，别当成用户按的暂停
    private var ignoreNextPause = false
    /// 上一次看到的播放状态：用来分辨「用户在暂停」和「根本没起来」
    private var lastToolStatus: AVPlayer.TimeControlStatus = .paused

    init() {
        // 关掉系统自动等待：开着它缓冲一抖系统就把速率清零、变回暂停键，
        // 用户点播放又立刻停，表现就是暂停键反复弹出。缓冲不足由监管循环拉起
        player.automaticallyWaitsToMinimizeStalling = false
    }

    /// 失败时可读的原因（给界面显示）
    var failureMessage: String? {
        if case .failed(let message) = phase { return message }
        return nil
    }

    var currentTime: Double {
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? seconds : 0
    }

    // MARK: - 对外

    /// 起播（进播放页、换视频）
    func load(url: URL, resumeTime: Double, playbackRate: Double) {
        currentURL = url
        self.resumeTime = resumeTime
        self.playbackRate = playbackRate
        relinkAttempts = 0
        sameLinkRebuilds = 0
        awaitingSince = nil
        hasEverPlayed = false
        usedFinalGrace = false
        userPaused = false
        lastToolStatus = .paused
        lastDeliveredLink = ""
        lastDeliveredAt = .distantPast
        attachItem(url: url, resume: resumeTime)
    }

    /// 上层重新解析回来了（字符串可能和当前完全一样）
    func deliverFreshLink(_ url: URL) {
        awaitingSince = nil
        let key = url.absoluteString
        // 上层一次解析会让 onChange(of: videoLink) 与 resolveToken 各送一遍，
        // 第二遍再建一个 item 就等于白黑一下，这里只认 1.5 秒内的第一遍
        // （正在等新地址时不算重复——那时确实要按这条地址判断）
        let isDuplicate = key == lastDeliveredLink
            && Date().timeIntervalSince(lastDeliveredAt) < 1.5
            && phase != .resolving
        lastDeliveredLink = key
        lastDeliveredAt = Date()
        if isDuplicate { return }
        let isSameLink = key == currentURL?.absoluteString
        currentURL = url
        if isSameLink {
            // 只有「正处在要新地址的状态」时，同一条地址才算一次无效尝试。
            // 平时重复投递同一条（onChange 与 token 都会送）不该被记成失败
            if phase == .resolving {
                sameLinkRebuilds += 1
            }
            if sameLinkRebuilds >= 3 {
                // 上层始终拿不到新地址：说明这条视频的播放地址已经彻底失效
                monitor?.cancel()
                monitor = nil
                phase = .failed("播放地址已失效，返回重进可重新解析")
                return
            }
        } else {
            sameLinkRebuilds = 0
        }
        // 换地址时从「真实进度」接着播，不回到进页面时那个续播点
        let now = currentTime
        attachItem(url: url, resume: now > 1 ? now : resumeTime)
    }

    /// 用户点「重试」：直接重新要地址
    func retry() {
        relinkAttempts = 0
        sameLinkRebuilds = 0
        awaitingSince = nil
        usedFinalGrace = false
        needFreshLink(reason: nil)
    }

    /// 离场
    func stop() {
        monitor?.cancel()
        monitor = nil
        pendingSeekToken = nil
        awaitingSince = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        phase = .idle
    }

    /// 跳转（自定义快进快退按钮 / 双击快进）
    func seek(to seconds: Double, playAfter: Bool) {
        guard let item = player.currentItem else { return }
        let duration = item.duration.seconds
        var target = seconds
        if duration.isFinite, duration > 1.5 {
            target = min(max(target, 0), duration - 0.4)
        }
        guard target.isFinite else { return }
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: resumeTolerance,
                    toleranceAfter: resumeTolerance) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                self.lastProgress = target
                self.stallSeconds = 0
                self.forcePlays = 0
                if playAfter { self.playNow() }
            }
        }
    }

    /// 倍速变了
    func updatePlaybackRate(_ rate: Double) {
        playbackRate = rate
        if player.timeControlStatus == .playing {
            playNow()
        }
    }

    // MARK: - 内部

    private var resumeTolerance: CMTime {
        CMTime(seconds: 0.5, preferredTimescale: 600)
    }

    private func playNow() {
        let rate = playbackRate > 0.05 ? Float(playbackRate) : 1.0
        player.playImmediately(atRate: rate)
    }

    /// 挂 item：只换 item、绝不换 player
    private func attachItem(url: URL, resume: Double) {
        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": ["User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", "Referer": "https://www.bilibili.com"]])
        let item = AVPlayerItem(asset: asset)
        // 只攒 2 秒：攒多了首帧就得等，2 秒够盖住一次抖动
        item.preferredForwardBufferDuration = 2
        strippedAudio = false
        lastProgress = -1
        lastBufferedEnd = 0
        stallSeconds = 0
        forcePlays = 0
        player.automaticallyWaitsToMinimizeStalling = false
        player.replaceCurrentItem(with: item)
        phase = hasEverPlayed ? .stalled : .loading

        if resume > 1.2 {
            // 容差 seek 到续播点，但绝不死等：0.7 秒没回来就先用已有数据播起来，
            // 免得为落到某一帧把首帧一直挡在后面（这就是「等半天才出画」的由来）
            let token = UUID()
            pendingSeekToken = token
            player.seek(to: CMTime(seconds: resume, preferredTimescale: 600),
                        toleranceBefore: resumeTolerance,
                        toleranceAfter: resumeTolerance) { [weak self] _ in
                guard let self else { return }
                Task { @MainActor in
                    guard self.pendingSeekToken == token else { return }
                    self.pendingSeekToken = nil
                    self.playNow()
                }
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 700_000_000)
                guard self.pendingSeekToken == token else { return }
                self.pendingSeekToken = nil
                self.playNow()
            }
        } else {
            playNow()
        }
        startMonitor()
    }

    private func startMonitor() {
        monitor?.cancel()
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if Task.isCancelled { return }
                guard let self else { return }
                let shouldStop = await MainActor.run { self.tick() }
                if shouldStop { return }
            }
        }
    }

    /// 0.5 秒一拍。返回 true 表示这一轮监管结束（进入换地址流程或已到终态）
    private func tick() -> Bool {
        guard let item = player.currentItem else { return false }
        if item.status == .readyToPlay, !strippedAudio {
            strippedAudio = true
            // 多余音轨在 readyToPlay、开播前就掐掉：播到一半动音轨，AVPlayer 会卡回暂停
            item.keepSingleAudioTrack()
            ignoreNextPause = true
            playNow()
        }
        if item.status == .failed {
            // 不结束监控：needFreshLink 之后还要靠这条循环盯「上层 6 秒没送地址」的兜底
            needFreshLink(reason: itemErrorText(item))
            return false
        }
        if let since = awaitingSince {
            // 上层 6 秒没把地址送回来：自己先用当前地址重挂一次（换条连接）
            if Date().timeIntervalSince(since) > 6 {
                awaitingSince = nil
                if let url = currentURL {
                    attachItem(url: url, resume: currentTime > 1 ? currentTime : resumeTime)
                }
            }
            return false
        }
        let status = player.timeControlStatus
        let now0 = currentTime
        let range0 = item.loadedTimeRanges.last?.timeRangeValue
        let bufferedEnd0 = range0.map { $0.start.seconds + $0.duration.seconds } ?? 0
        // 只有「确实播起来过 → 暂停」且缓冲里还有后续数据，才算用户自己按的暂停；
        // 缓冲耗尽被系统掐停、掐音轨后的假暂停、或从没播起来的一直 .paused，都不能当用户暂停放过
        if lastToolStatus == .playing, status == .paused {
            let duration = item.duration.seconds
            let nearEnd = duration.isFinite && duration > 1 && now0 >= duration - 1.0
            userPaused = hasEverPlayed && !ignoreNextPause
                && !item.isPlaybackBufferEmpty
                && (bufferedEnd0 > now0 + 0.35 || nearEnd)
        }
        if status == .playing {
            userPaused = false
            ignoreNextPause = false
        }
        lastToolStatus = status
        switch status {
        case .paused where userPaused:
            // 用户在暂停：一律不碰，也不累计卡顿
            stallSeconds = 0
            forcePlays = 0
            lastProgress = currentTime
            if hasEverPlayed { phase = .playing }
            return false
        case .playing:
            hasEverPlayed = true
            phase = .playing
            stallSeconds = 0
            forcePlays = 0
            lastProgress = currentTime
            relinkAttempts = 0
            return false
        default:
            break
        }
        let now = currentTime
        if now > lastProgress + 0.2 {
            lastProgress = now
            stallSeconds = 0
            forcePlays = 0
            if phase != .playing { phase = hasEverPlayed ? .playing : .loading }
            return false
        }
        if now > lastProgress { lastProgress = now }
        // 停着但手头已有能播的数据（缓冲暂停 / 假暂停）：立刻点起来，可反复重试，不会卡成死循环
        if status != .playing, item.status == .readyToPlay,
           bufferedEnd0 > now + 0.08, !userPaused {
            stallSeconds += 0.5
            forcePlays += 1
            phase = hasEverPlayed ? .playing : .loading
            playNow()
            if stallSeconds >= 6 {
                needFreshLink(reason: nil)
                return true
            }
            return false
        }
        // 缓冲还在往后长：数据确实在来，只是慢。这种情况一直算「卡死」就会把一条
        // 正在下载的好连接扔掉重来 —— 越重越慢，正是「比初版还慢」的元凶
        if let buffered = loadedEnd(item), buffered > lastBufferedEnd + 0.05 {
            lastBufferedEnd = buffered
            stallSeconds = Swift.max(0, stallSeconds - 0.5)
            if phase == .stalled { phase = hasEverPlayed ? .playing : .loading }
            // 缓冲还在长，但如果已经攒了能播的数据却还是停着（只是没起播/被掐停），
            // 立刻把已有数据播出去，别一直干等
            if item.status == .readyToPlay, buffered > now + 0.3, forcePlays < 6 {
                forcePlays += 1
                playNow()
            }
            return false
        }
        stallSeconds += 0.5
        phase = .stalled
        // 1 秒还没往前走：把已经拿到的数据播出去（一段停顿最多催 6 次；往前播了会回补）
        if stallSeconds >= 1, forcePlays < 6, item.status == .readyToPlay {
            forcePlays += 1
            playNow()
            return false
        }
        // 6 秒还没往前走：这条连接已经没救，换一份地址，不在原地重挂
        if stallSeconds >= 6 {
            needFreshLink(reason: nil)
            return true
        }
        return false
    }

    private func needFreshLink(reason: String?) {
        player.pause()
        stallSeconds = 0
        forcePlays = 0
        guard relinkAttempts < maxRelinkAttempts, let onNeedFreshLink else {
            // 换地址次数用尽：先给一次「最后一次」——让上层清掉预取的死地址再解析一遍，
            // 拿回来能播就自动恢复（用户在详情页退回重进也是同一条路径），拿不回来才报错
            if !usedFinalGrace, let onNeedFreshLink {
                usedFinalGrace = true
                awaitingSince = Date()
                onNeedFreshLink()
                return
            }
            monitor?.cancel()
            monitor = nil
            phase = .failed(reason ?? "播放地址失效（换 \(relinkAttempts) 次地址仍失败）")
            return
        }
        relinkAttempts += 1
        awaitingSince = Date()
        phase = .resolving
        onNeedFreshLink()
    }

    /// 已经下载到哪一秒（loadedTimeRanges 的末尾）
    private func loadedEnd(_ item: AVPlayerItem) -> Double? {
        guard let range = item.loadedTimeRanges.last?.timeRangeValue else { return nil }
        let end = range.start.seconds + range.duration.seconds
        return end.isFinite ? end : nil
    }

    private func itemErrorText(_ item: AVPlayerItem) -> String {
        if let error = item.error {
            let nsError = error as NSError
            return "播放失败 \(nsError.domain) \(nsError.code)"
        }
        return "播放失败"
    }
}


#if os(watchOS)
/// 起播一律按 .playback 配置并激活：没会话时手表上容易被系统掐停、点播放立刻又暂停。
/// 只有开了「允许后台播放」才套 longFormAudio 策略（后台长音频要用它）。
func configureWatchAudioSession(longFormAudio: Bool = false) {
    let session = AVAudioSession.sharedInstance()
    if longFormAudio {
        do {
            try session.setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
        } catch {
            do {
                try session.setCategory(.playback, mode: .default, options: [])
            } catch {
                print("Failed to configure AVAudioSession: \(error)")
            }
        }
    } else {
        do {
            try session.setCategory(.playback, mode: .default, options: [])
        } catch {
            print("Failed to configure AVAudioSession: \(error)")
        }
    }
    activateWatchAudioSession(3)
}

func activateWatchAudioSession(_ remaining: Int) {
    do {
        try AVAudioSession.sharedInstance().setActive(true)
    } catch {
        print("Failed to activate AVAudioSession: \(error)")
        guard remaining > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                activateWatchAudioSession(remaining - 1)
            }
        }
    }
}
#endif
