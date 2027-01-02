//
//
//  DownloadsView.swift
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
import Combine
import DarockUI
import SwiftUI
import Dynamic
import Alamofire
import MarqueeText
import AVFoundation
import SDWebImageSwiftUI
#if os(watchOS)
import WatchKit
#endif

var downloadingProgressDataList = [(pts: PassthroughSubject<DownloadTaskDetailData, Never>, isFinished: Bool)]()
var failedDownloadTasks = [Int]()
var downloadResumeDatas = [Int: [String: String]]()
var videoDownloadRequests = [DownloadRequest]()

/// 中断下载的重试源：保留原始直链、请求头、目标路径和元数据，
/// 这样即使失败时没有拿到系统 resumeData，重试也能重新下载并落到 dlds 下。
struct DownloadRetrySource {
    var url: String
    var headers: HTTPHeaders
    var destinationPath: String
    var details: [String: String]
    var setKey: String
}
var downloadRetrySources = [Int: DownloadRetrySource]()
var downloadAutoRetryCounts = [Int: Int]()
let maxDownloadAutoRetries = 3

extension Notification.Name {
    static let kariDownloadFinished = Notification.Name("KariDownloadFinished")
}

/// 下载专用会话：放宽单次请求超时和等待网络，避免手表 Wi-Fi/蓝牙切换时
/// 一断网就把整个下载直接判失败；系统等待网络恢复后会继续请求。
let videoDownloadSession: Session = {
    let configuration = URLSessionConfiguration.default
    configuration.timeoutIntervalForRequest = 120
    configuration.timeoutIntervalForResource = 604800
    configuration.waitsForConnectivity = true
    return Session(configuration: configuration)
}()

func hasActiveDownload() -> Bool {
    guard !downloadingProgressDataList.isEmpty else { return false }
    for index in downloadingProgressDataList.indices {
        if !downloadingProgressDataList[index].isFinished && !failedDownloadTasks.contains(index) {
            return true
        }
    }
    return false
}

/// 只要还有下载任务在跑，就保持手表不自动息屏；播完/失败后再恢复系统默认。
/// 之前只在进入「下载列表」页时设置，停留在下载提示页或退回详情页就会因息屏而中断。
func updateDownloadIdleState() {
#if os(watchOS)
    if hasActiveDownload() {
        Dynamic.PUICApplication.sharedPUICApplication().setExtendedIdleTime(3600.0, disablesSleepGesture: true, wantsAutorotation: false)
    } else {
        Dynamic.PUICApplication.sharedPUICApplication().extendedIdleTime = 0.0
        Dynamic.PUICApplication.sharedPUICApplication().disablesSleepGesture = false
    }
#endif
}

/// 发起或重试一个下载任务。成功时按真实落盘文件名写元数据并通知离线缓存页刷新；
/// 非用户主动取消的失败会自动重连（最多 maxDownloadAutoRetries 次），避免网络抖动直接中断。
func beginOrRetryVideoDownload(index: Int, source: DownloadRetrySource) {
    guard index >= 0, index < downloadingProgressDataList.count else { return }
    guard !source.url.isEmpty, URL(string: source.url) != nil, !source.destinationPath.isEmpty else {
        if !failedDownloadTasks.contains(index) {
            failedDownloadTasks.append(index)
        }
        updateDownloadIdleState()
        return
    }
    let destination: DownloadRequest.Destination = { _, _ in
        return (URL(fileURLWithPath: source.destinationPath), [.removePreviousFile, .createIntermediateDirectories])
    }
    let request = videoDownloadSession.download(source.url, headers: source.headers, to: destination)
        .downloadProgress { p in
            guard index < downloadingProgressDataList.count else { return }
            downloadingProgressDataList[index].pts.send(.init(data: .init(progress: p.fractionCompleted, currentSize: p.completedUnitCount, totalSize: p.totalUnitCount), videoDetails: source.details))
        }
        .response { r in
            guard index < downloadingProgressDataList.count else { return }
            let filePath = r.fileURL?.path ?? source.destinationPath
            let statusCode = r.response?.statusCode ?? 0
            let fileExists = FileManager.default.fileExists(atPath: filePath)
            let fileSize = ((try? FileManager.default.attributesOfItem(atPath: filePath))?[.size] as? NSNumber)?.int64Value ?? 0
            let isSuccess = r.error == nil && (200..<300).contains(statusCode) && fileExists && fileSize > 0
            if isSuccess {
                var detTmp = source.details
                detTmp.removeValue(forKey: "SetKey")
                detTmp.updateValue(filePath, forKey: "Path")
                detTmp.updateValue(String(Date.now.timeIntervalSince1970), forKey: "Time")
                // 元数据 key 必须和 dlds 里的真实文件名一致，否则离线缓存页扫不到刚下载的文件
                let savedName = URL(fileURLWithPath: filePath).deletingPathExtension().lastPathComponent
                let metadataKey = savedName.isEmpty ? source.setKey : savedName
                if !metadataKey.isEmpty {
                    UserDefaults.standard.set(detTmp, forKey: metadataKey)
                }
                downloadingProgressDataList[index].isFinished = true
                downloadRetrySources.removeValue(forKey: index)
                downloadResumeDatas.removeValue(forKey: index)
                downloadAutoRetryCounts.removeValue(forKey: index)
                let resumePath = NSHomeDirectory() + "/tmp/VideoDownloadResumeData\(index).drkdatav"
                try? FileManager.default.removeItem(atPath: resumePath)
                NotificationCenter.default.post(name: .kariDownloadFinished, object: nil)
                updateDownloadIdleState()
            } else {
                // 失败/HTTP 错误时不留半截或错误响应文件在 dlds 里
                try? FileManager.default.removeItem(atPath: source.destinationPath)
                let resumePath = NSHomeDirectory() + "/tmp/VideoDownloadResumeData\(index).drkdatav"
                if FileManager.default.fileExists(atPath: resumePath) {
                    try? FileManager.default.removeItem(atPath: resumePath)
                }
                if let resumeData = r.resumeData {
                    try? resumeData.write(to: URL(filePath: resumePath))
                }
                let isCancelled = (r.error as NSError?)?.code == NSURLErrorCancelled
                let retryCount = downloadAutoRetryCounts[index] ?? 0
                if !isCancelled && retryCount < maxDownloadAutoRetries && downloadRetrySources[index] != nil {
                    downloadAutoRetryCounts[index] = retryCount + 1
                    // 自动重连期间仍保持进行中状态，不把任务标成失败
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        guard index < downloadingProgressDataList.count,
                              !downloadingProgressDataList[index].isFinished,
                              !failedDownloadTasks.contains(index),
                              let latestSource = downloadRetrySources[index] else { return }
                        beginOrRetryVideoDownload(index: index, source: latestSource)
                    }
                    updateDownloadIdleState()
                } else {
                    downloadAutoRetryCounts.removeValue(forKey: index)
                    if !failedDownloadTasks.contains(index) {
                        failedDownloadTasks.append(index)
                    }
                    updateDownloadIdleState()
                }
            }
        }
    if index < videoDownloadRequests.count {
        videoDownloadRequests[index] = request
    } else {
        videoDownloadRequests.append(request)
    }
    updateDownloadIdleState()
}

struct DownloadsView: View {
    public static var willPlayVideoPath = ""
    @State private var metadatas = [[String: String]]()
    @State private var isPlayerPresented = false
    @State private var vRootPath = ""
    @State private var searchInput = ""
    var body: some View {
        List {
            Section {
                if !metadatas.isEmpty {
                    ForEach(0..<metadatas.count, id: \.self) { i in
                        if metadatas[i]["notGet"] == nil {
                            if searchInput.isEmpty || metadatas[i]["Title"]!.contains(searchInput) {
                                Button(action: {
                                    DownloadsView.willPlayVideoPath = vRootPath + "/" + metadatas[i]["Path"]!
                                    isPlayerPresented = true
                                }, label: {
                                    HStack {
                                        WebImage(url: URL(string: metadatas[i]["Pic"]! + "@100w")!, options: [.progressiveLoad, .scaleDownLargeImages])
                                            .placeholder {
                                                RoundedRectangle(cornerRadius: 7)
                                                    .frame(width: 50, height: 30)
                                                    .foregroundColor(Color(hex: 0x3D3D3D))
                                                    .redacted(reason: .placeholder)
                                            }
                                            .resizable()
                                            .scaledToFit()
                                            .frame(width: 50)
                                            .cornerRadius(7)
                                        VStack {
                                            Text(metadatas[i]["Title"]!)
                                                .font(.system(size: 14, weight: .bold))
                                                .lineLimit(3)
                                            HStack {
                                                Image(systemName: "person")
                                                Text(metadatas[i]["UP"]!)
                                                    .offset(x: -3)
                                                Spacer()
                                            }
                                            .lineLimit(1)
                                            .font(.system(size: 11))
                                            .opacity(0.6)
                                        }
                                    }
                                })
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive, action: {
                                        let filePath = vRootPath + "/" + metadatas[i]["Path"]!
                                        let bvidKey = metadatas[i]["BV"] ?? ""
                                        
                                        DispatchQueue.global(qos: .userInitiated).async {
                                            do {
                                                // 检查文件是否存在
                                                if FileManager.default.fileExists(atPath: filePath) {
                                                    try FileManager.default.removeItem(atPath: filePath)
                                                }
                                                
                                                // 删除 UserDefaults 中的元数据
                                                if !bvidKey.isEmpty {
                                                    UserDefaults.standard.removeObject(forKey: bvidKey)
                                                }
                                                
                                                DispatchQueue.main.async {
                                                    metadatas.remove(at: i)
                                                }
                                            } catch {
                                                DispatchQueue.main.async {
                                                    tipWithText("删除失败", symbol: "xmark.circle.fill")
                                                }
                                            }
                                        }
                                    }, label: {
                                        Image(systemName: "xmark.bin.fill")
                                    })
                                    #if os(watchOS)
                                    Button(action: {
                                        var filePath = vRootPath + "/" + metadatas[i]["Path"]!
                                        if !FileManager.default.fileExists(atPath: filePath),
                                           let fileName = metadatas[i]["Path"]?.split(separator: "/").last {
                                            filePath = vRootPath + "/" + String(fileName)
                                        }
                                        if !FileManager.default.fileExists(atPath: filePath),
                                           let bvid = metadatas[i]["BV"], !bvid.isEmpty,
                                           let matched = (try? FileManager.default.contentsOfDirectory(atPath: vRootPath))?
                                            .first(where: { $0.hasPrefix(bvid) }) {
                                            filePath = vRootPath + "/" + matched
                                        }
                                        guard FileManager.default.fileExists(atPath: filePath) else {
                                            tipWithText("缓存文件不存在", symbol: "xmark.circle.fill")
                                            return
                                        }
                                        playAudio(url: URL(fileURLWithPath: filePath).absoluteString,
                                                  id: metadatas[i]["BV"] ?? "",
                                                  coverUrl: metadatas[i]["Pic"])
                                    }, label: {
                                        Image(systemName: "music.note")
                                    })
                                    #endif
                                }
                            }
                        } else {
                            
                        }
                    }
                }
            }
        }
        .navigationTitle("离线缓存")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $isPlayerPresented, content: { OfflineVideoPlayer() })
        .searchable(text: $searchInput)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(destination: { DownloadingListView() }, label: {
                    Image(systemName: "list.bullet.below.rectangle")
                })
            }
        }
        .onAppear {
            reloadMetadatas()
        }
        .onReceive(NotificationCenter.default.publisher(for: .kariDownloadFinished)) { _ in
            reloadMetadatas()
        }
    }

    /// 重新扫描 dlds 并刷新离线缓存列表。
    /// 下载完成后会发通知触发这里，避免停留在缓存页或返场 onAppear 不触发时看不到新文件。
    private func reloadMetadatas() {
        vRootPath = String(AppFileManager(path: "dlds").GetPath("").path)
        metadatas.removeAll()
        let files = AppFileManager(path: "dlds").GetRoot() ?? [[String: String]]()
        for file in files {
            if !Bool(file["isDirectory"]!)! {
                let name = file["name"]!
                let nameWithOutSuffix = String(name.split(separator: ".")[0])
                if UserDefaults.standard.dictionary(forKey: nameWithOutSuffix) != nil {
                    var dicV = UserDefaults.standard.dictionary(forKey: nameWithOutSuffix)! as! [String: String]
                    dicV.updateValue(nameWithOutSuffix, forKey: "BV")
                    if let p = dicV["Path"] {
                        if p.contains("/") {
                            dicV.updateValue(String(p.split(separator: "/").last!), forKey: "Path")
                        }
                    }
                    if nameWithOutSuffix.count > 12 {
                        dicV.updateValue("true", forKey: "IsParted")
                    } else {
                        dicV.updateValue("false", forKey: "IsParted")
                    }
                    metadatas.append(dicV)
                } else {
                    // 有文件没元数据（进度满了但收尾断流等情况）：以前直接丢弃不显示，
                    // 用户会以为下载丢了。这里用文件名兜底，至少能播放/删除。
                    let baseName = String(name.split(separator: ".")[0])
                    var fallbackMetadata = [String: String]()
                    fallbackMetadata.updateValue(baseName, forKey: "Title")
                    fallbackMetadata.updateValue("", forKey: "Pic")
                    fallbackMetadata.updateValue("", forKey: "UP")
                    fallbackMetadata.updateValue(name, forKey: "Path")
                    fallbackMetadata.updateValue(baseName, forKey: "BV")
                    fallbackMetadata.updateValue(baseName.count > 12 ? "true" : "false", forKey: "IsParted")
                    fallbackMetadata.updateValue("0", forKey: "Time")
                    metadatas.append(fallbackMetadata)
                }
            }
        }
        metadatas.sort { Double($0["Time"] ?? "0.0")! > Double($1["Time"] ?? "0.0")! }
    }
}

struct DownloadingListView: View {
    @State private var downloadProgresses = [Double]()
    @State private var downloadedSizes = [Int64]()
    @State private var totalSizes = [Int64]()
    @State private var videoDetails = [[String: String]]()
    @State private var localFailedDownloadTasks = [Int]()
    @State private var localFinishedDownloadTasks = [Int]()
    @State private var localVariableUpdateTimer: Timer?
    var body: some View {
        List {
            if downloadingProgressDataList.count != 0 && totalSizes.count != 0 {
                ForEach(0..<downloadingProgressDataList.count, id: \.self) { i in
                    if !localFailedDownloadTasks.contains(i) {
                        // 只认 isFinished：进度 100% 但响应还没收尾（元数据没写）时不要提前显示「已完成」；
                        // 用本地 State 镜像触发 SwiftUI 刷新，避免全局数组改动后页面停在 100%
                        if !localFinishedDownloadTasks.contains(i) && !(downloadingProgressDataList[from: i]?.isFinished ?? false) {
                            if let downloadProgress = downloadProgresses[from: i], let downloadSize = downloadedSizes[from: i], let totalSize = totalSizes[from: i] {
                                VStack {
                                    HStack {
                                        Spacer()
                                        Text("Download.num.\(i + 1)")
                                            .bold()
                                        Spacer()
                                    }
                                    MarqueeText(text: videoDetails[i]["Title"] ?? "", font: .systemFont(ofSize: 17), leftFade: 5, rightFade: 5, startDelay: 1.5)
                                    ProgressView(value: downloadProgress * 100, total: 100.0)
                                    HStack {
                                        Spacer()
                                        Text("\(String(format: "%.2f", downloadProgress * 100) + " %")")
                                        Spacer()
                                    }
                                    HStack {
                                        Spacer()
                                        Text("\(String(format: "%.2f", Double(downloadSize) / 1024 / 1024))MB / \(String(format: "%.2f", Double(totalSize) / 1024 / 1024))MB")
                                            .font(.system(size: 16, weight: .bold))
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.1)
                                        Spacer()
                                    }
                                }
                                .swipeActions {
                                    Button(role: .destructive, action: {
                                        videoDownloadRequests[i].cancel()
                                    }, label: {
                                        Image(systemName: "xmark.circle.fill")
                                    })
                                }
                                .onReceive(downloadingProgressDataList[i].pts) { data in
                                    downloadProgresses[i] = data.data.progress
                                    downloadedSizes[i] = data.data.currentSize
                                    totalSizes[i] = data.data.totalSize
                                    videoDetails[i] = data.videoDetails
                                }
                            }
                        } else {
                            VStack {
                                HStack {
                                    Spacer()
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundColor(.green)
                                    Text("Download.finished.\(i + 1)")
                                    Spacer()
                                }
                                // TODO: VideoCard refer to DownloadsView item
                            }
                        }
                    } else {
                        Button(action: {
                            retryFailedDownload(i)
                        }, label: {
                            VStack {
                                HStack {
                                    Spacer()
                                    Text("Download.paused.\(i + 1)")
                                    Spacer()
                                }
                                HStack {
                                    Spacer()
                                    Text("Download.tap-2-retry")
                                        .font(.footnote)
                                        .opacity(0.65)
                                    Spacer()
                                }
                            }
                        })
                    }
                }
            } else {
                Text("Download.nothing")
            }
        }
        .navigationTitle("Download.list")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            downloadProgresses = Array(repeating: 0.0, count: downloadingProgressDataList.count)
            downloadedSizes = Array(repeating: 0, count: downloadingProgressDataList.count)
            totalSizes = Array(repeating: 0, count: downloadingProgressDataList.count)
            videoDetails = Array(repeating: [:], count: downloadingProgressDataList.count)
            localFinishedDownloadTasks = downloadingProgressDataList.enumerated().compactMap { $0.element.isFinished ? $0.offset : nil }
            updateDownloadIdleState()
            localVariableUpdateTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
                localFailedDownloadTasks = failedDownloadTasks
                localFinishedDownloadTasks = downloadingProgressDataList.enumerated().compactMap { $0.element.isFinished ? $0.offset : nil }
            }
        }
        .onDisappear {
            localVariableUpdateTimer?.invalidate()
            updateDownloadIdleState()
        }
    }

    /// 重试中断的下载。
    /// 原来是在后台队列里直接 `failedDownloadTasks.remove(at: i)`——i 是下载序号，
    /// 不是失败数组下标，失败任务不是第 0 个（或连点两次）时就 index out of range 闪退；
    /// 后台改数组、主线程定时器读也会撞车。这里统一在主线程按值查下标，并给所有
    /// 按序号取的数组加边界保护。
    private func retryFailedDownload(_ i: Int) {
        guard i >= 0, i < downloadingProgressDataList.count else { return }
        if let pos = failedDownloadTasks.firstIndex(of: i) {
            failedDownloadTasks.remove(at: pos)
        }
        guard let source = downloadRetrySources[i] else {
            tipWithText("无法续传，请重新下载", symbol: "exclamationmark.circle.fill")
            return
        }
        downloadAutoRetryCounts.removeValue(forKey: i)
        localFinishedDownloadTasks.removeAll(where: { $0 == i })
        downloadingProgressDataList[i].isFinished = false
        let resumePath = NSHomeDirectory() + "/tmp/VideoDownloadResumeData\(i).drkdatav"
        try? FileManager.default.removeItem(atPath: resumePath)
        beginOrRetryVideoDownload(index: i, source: source)
    }
}

#if os(watchOS)
/// 屏宽只在启动时取一次：WKInterfaceDevice 每次访问都是跨进程调用，写在 body 里会每帧重算
private let offlineScreenSize = WKInterfaceDevice.current().screenBounds.size
#endif

struct OfflineVideoPlayer: View {
    var path: String?
    /// 上一次跳转的时间：同一次点击被两条路各收一次时只认第一次，
    /// 连着跳两次会让 AVPlayer 在手表上多起一路音频（同一个音频播两遍）
    @State private var lastSeekAt = Date.distantPast
    /// 与在线页同一套：记录播放状态，跳转完成时据此决定是否续播
    @State private var cachedPlayerTimeControlStatus = AVPlayer.TimeControlStatus.paused
    /// 播放器是否已建：onAppear 可能被调多次（切页、转横屏），每调一次新建一台 = 双音轨
    @State private var isPlayerPrepared = false
    /// 双击快进快退时浮出的图标：一闪就淡出，界面上不留常驻按钮
    @State private var skipHintSymbol: String? = nil
    @State private var skipHintTask: Task<Void, Never>? = nil
    @State private var tabviewChoseTab = 1
    @State private var isFullScreen = false
    @Environment(\.scenePhase) private var scenePhase
    /// 与在线页同一套：先固定一台空 AVPlayer，进页面只 replaceCurrentItem，
    /// 不换 player、不在 init 里反复建新播放器（View init 每次刷新都会跑，等于每 0.3 秒新建一台抢音频会话）
    @State private var player: AVPlayer! = AVPlayer()
    /// 播放监管（与在线页同一套判据）：只看播放时间有没有往前走
    @State private var monitorTask: Task<Void, Never>? = nil
    @State private var endObserverToken: NSObjectProtocol? = nil
    @State private var playbackSpeed = 1.0
    /// 长按右半边临时 2 倍速中：只改播放速率，不改设置里的倍速
    @State private var isLongPressFastForwarding = false
    @State private var jumpToInput = ""
    @AppStorage("IsVideoBrightnessEnabled") private var isVideoBrightnessEnabled = true
    @AppStorage("VideoBrightnessDim") private var videoBrightnessDim = 0.0

    init(path: String? = nil) {
        self.path = path
    }

    /// 当前实际播放倍速：长按快进期间固定 2 倍，其它时候用设置里的倍速
    var effectivePlaybackRate: Double {
        isLongPressFastForwarding ? 2.0 : playbackSpeed
    }

    var body: some View {
        #if os(watchOS)
        TabView(selection: $tabviewChoseTab) {
            VideoPlayer(player: player)
                // 与在线播放页同一套：双击左右外侧 1/4 竖向长条快退/快进 10 秒，识别挂在 UIKit 层。
                // 这里用透明背景的安装器把识别器挂到窗口上，落点按窗口坐标归一化，
                // 不能用 withTouchZoomGesture 包住 VideoPlayer，否则会把画面缩成中间小窗
                .background(
                    WatchSkipDoubleTapInstaller(isActive: tabviewChoseTab == 1, onDoubleTap: { point in
                        guard tabviewChoseTab == 1 else { return }
                        handleSkipDoubleTap(at: point)
                    }, onLongPressBegan: { point in
                        guard tabviewChoseTab == 1 else { return }
                        handleLongPressFastForwardBegan(at: point)
                    }, onLongPressEnded: {
                        handleLongPressFastForwardEnded()
                    })
                    .frame(width: isFullScreen ? offlineScreenSize.height : offlineScreenSize.width,
                           height: isFullScreen ? offlineScreenSize.width : offlineScreenSize.height)
                )
                .overlay {
                    if isVideoBrightnessEnabled && videoBrightnessDim > 0.001 {
                        Rectangle()
                            .fill(Color.black)
                            .opacity(videoBrightnessDim)
                            .allowsHitTesting(false)
                    }
                }
                .overlay {
                    // 10 秒键不再做成常驻圆钮：双击触发，动作时浮一个图标再淡出
                    if let skipHintSymbol {
                        Image(systemName: skipHintSymbol)
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(12)
                            .background(.ultraThinMaterial, in: Circle())
                            .allowsHitTesting(false)
                            .transition(.opacity)
                    }
                }
                .rotationEffect(.degrees(isFullScreen ? 90 : 0))
                // v10 离线播放器 UI：VideoPlayer 直接铺满整屏，不能套一层 hosting controller，
                // 否则系统会把整块播放控件缩成中间一块 16:9 小窗、四周留黑
                .frame(width: isFullScreen ? offlineScreenSize.height : offlineScreenSize.width,
                       height: isFullScreen ? offlineScreenSize.width : offlineScreenSize.height)
                .offset(y: isFullScreen ? 20 : 0)
                .ignoresSafeArea()
                ._statusBarHidden(true)
                .tag(1)
            List {
                Section {
                    Button(action: {
                        isFullScreen.toggle()
                        tabviewChoseTab = 1
                    }, label: {
                        if isFullScreen {
                            Label("恢复", systemImage: "arrow.down.forward.and.arrow.up.backward")
                        } else {
                            Label("全屏", systemImage: "arrow.down.backward.and.arrow.up.forward")
                        }
                    })
                } header: {
                    Text("画面")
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
                        player.rate = Float(playbackSpeed)
                    }
                    TextField("跳转到...(秒)", text: $jumpToInput) {
                        if let jt = Double(jumpToInput), player != nil {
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
        .tabViewStyle(.page)
        .ignoresSafeArea()
        .toolbar(.hidden, for: .navigationBar)
        .onReceive(player.publisher(for: \.timeControlStatus)) { status in
            cachedPlayerTimeControlStatus = status
        }
        .onChange(of: tabviewChoseTab) {
            if tabviewChoseTab != 1 {
                handleLongPressFastForwardEnded()
            }
        }
        .onChange(of: scenePhase) {
            let backgroundAudioEnabled = UserDefaults.standard.object(forKey: "ExternalSound") == nil
                ? true
                : UserDefaults.standard.bool(forKey: "ExternalSound")
            if scenePhase == .active {
                activateWatchAudioSession(3)
            } else if scenePhase == .background, !backgroundAudioEnabled {
                // 关闭后台播放时后台会暂停，这里保留会话登记，才能从系统「播放中」手动继续
                configureWatchAudioSession(longFormAudio: false)
            }
        }
        .onAppear {
            // 已经准备好且 item 还挂着才跳过；退出时会把 item 摘掉，重新进入要重新准备
            if isPlayerPrepared, player.currentItem != nil { return }
            isPlayerPrepared = true
            // 音频模式是全局单例播放器，它还挂着同一个视频时先停掉
            globalAudioPlayer.pause()
            #if os(watchOS)
            // 离线页以前一直没配音频会话：没激活的会话在手表上会被系统掐停，
            // 表现就是点播放一秒就自动暂停、再点还是暂停
            // 跟随设置里的「允许后台播放」开关（没存过值时默认开启）
            let backgroundAudioEnabled = UserDefaults.standard.object(forKey: "ExternalSound") == nil
                ? true
                : UserDefaults.standard.bool(forKey: "ExternalSound")
            configureWatchAudioSession(longFormAudio: backgroundAudioEnabled)
            #endif
            let asset = AVAsset(url: URL(fileURLWithPath: path == nil ? DownloadsView.willPlayVideoPath : path!))
            let item = AVPlayerItem(asset: asset)
            // 关掉自动等待：开着的话缓冲一抖就被系统掐成暂停，点播放又立刻停
            player.automaticallyWaitsToMinimizeStalling = false
            player.replaceCurrentItem(with: item)
            installEndObserver(for: item)
            startPlaybackMonitor()
        }
        .onDisappear {
            // 长按快进中离场：先把临时倍速恢复
            handleLongPressFastForwardEnded()
            // 退出播放页必须真正停掉并摘掉 item：只取消监控的话，
            // 在起播前一刻退出，播放器会在后台继续播；再进来又会多一台播放器同时响
            monitorTask?.cancel()
            monitorTask = nil
            if let token = endObserverToken {
                NotificationCenter.default.removeObserver(token)
                endObserverToken = nil
            }
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
        #else
        VideoPlayer(player: player)
            .onAppear {
                let asset = AVAsset(url: URL(fileURLWithPath: path == nil ? DownloadsView.willPlayVideoPath : path!))
                let item = AVPlayerItem(asset: asset)
                player = AVPlayer(playerItem: item)
            }
        #endif
    }
}

extension OfflineVideoPlayer {
    /// 容差：和在线页同一个量级（0.5 秒），别为了精确到帧把起播/拖动堵住
    static let seekTolerance = CMTime(seconds: 0.5, preferredTimescale: 600)

    /// 播完自动回到开头：否则播到末尾后再点播放没反应或只闪一秒
    func installEndObserver(for item: AVPlayerItem) {
        if let token = endObserverToken {
            NotificationCenter.default.removeObserver(token)
            endObserverToken = nil
        }
        let target = player
        endObserverToken = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main) { [weak target] _ in
                target?.seek(to: .zero)
                target?.pause()
            }
    }

    /// 本地文件卡死时原地重挂 item：同一台 player、同一段进度，
    /// 换掉的是那条已经废掉的解码会话。这是离线页唯一的自愈手段（没有地址可换）
    func reloadLocalItem() {
        guard let player else { return }
        let resume = player.currentTime().seconds
        let asset = AVAsset(url: URL(fileURLWithPath: path == nil ? DownloadsView.willPlayVideoPath : path!))
        let item = AVPlayerItem(asset: asset)
        player.replaceCurrentItem(with: item)
        installEndObserver(for: item)
        let target = resume.isFinite && resume > 1 ? resume : 0
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: Self.seekTolerance,
                    toleranceAfter: Self.seekTolerance) { _ in
            Task { @MainActor in
                let rate = effectivePlaybackRate > 0.05 ? effectivePlaybackRate : 1.0
                player.playImmediately(atRate: Float(rate))
            }
        }
    }

    /// 播放监管：0.5 秒一拍，判据只有一个 —— 播放时间有没有往前走。
    /// 往前走就不管；停顿超过 1 秒先把已有数据播出去（同一段最多 4 次）；
    /// 用户自己按了暂停（.paused）一律不碰。本地文件不需要换地址，连续 6 秒没进展就收工
    func startPlaybackMonitor() {
        monitorTask?.cancel()
        monitorTask = Task { @MainActor in
            var lastTime = player?.currentTime().seconds ?? 0
            var stallSeconds = 0.0
            var retriedInStall = 0
            var strippedAudio = false
            var lastStatus: AVPlayer.TimeControlStatus = .paused
            var hasPlayed = false
            var userPaused = false
            var ignoreNextPause = false
            var lastBufferedEnd = 0.0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if Task.isCancelled { return }
                guard let target = player, let item = target.currentItem else { return }
                if item.status == .failed {
                    // 本地文件没有「地址失效」这回事，卡死只可能是这条解码会话废了：
                    // 原地重挂 item（几百毫秒）比让用户退回重进快得多
                    reloadLocalItem()
                    lastTime = 0
                    stallSeconds = 0
                    retriedInStall = 0
                    continue
                }
                let rate = Float(effectivePlaybackRate > 0.05 ? effectivePlaybackRate : 1.0)
                if item.status == .readyToPlay, !strippedAudio {
                    strippedAudio = true
                    // 多音轨只留一条：在开播前处理，播到一半改音轨会把 AVPlayer 卡回暂停
                    item.keepSingleAudioTrack()
                    ignoreNextPause = true
                    // 就绪立刻起播：不再先停着等监控下一拍，进页面不会闪一下暂停键
                    target.playImmediately(atRate: rate)
                }
                let now = target.currentTime().seconds
                let status = target.timeControlStatus
                let range = item.loadedTimeRanges.last?.timeRangeValue
                let bufferedEnd = range.map { $0.start.seconds + $0.duration.seconds } ?? 0
                if status == .playing {
                    hasPlayed = true
                    userPaused = false
                    ignoreNextPause = false
                } else if status == .paused {
                    if lastStatus == .playing {
                        // 只有「确实播起来过 → 暂停」且缓冲里还有后续数据，才算用户自己按的暂停；
                        // 缓冲耗尽被系统掐停、掐音轨后的假暂停（或从没起来）都不能当用户暂停放过
                        let duration = item.duration.seconds
                        let nearEnd = duration.isFinite && duration > 1 && now >= duration - 1.0
                        userPaused = hasPlayed && !ignoreNextPause && !item.isPlaybackBufferEmpty
                            && (bufferedEnd > now + 0.35 || nearEnd)
                    }
                }
                lastStatus = status
                if userPaused {
                    // 用户自己按了暂停：一律不碰
                    lastTime = now
                    stallSeconds = 0
                    retriedInStall = 0
                    continue
                }
                if now.isFinite, now > lastTime + 0.2 {
                    lastTime = now
                    stallSeconds = 0
                    retriedInStall = 0
                    continue
                }
                if now.isFinite { lastTime = now }
                if bufferedEnd > lastBufferedEnd + 0.05 {
                    lastBufferedEnd = bufferedEnd
                    stallSeconds = Swift.max(0, stallSeconds - 0.5)
                }
                stallSeconds += 0.5
                // 停着但手头已有能播的数据（缓冲暂停 / 假暂停）：立刻点起来，可反复重试
                if status != .playing, !userPaused, item.status == .readyToPlay,
                   bufferedEnd > now + 0.08 {
                    retriedInStall += 1
                    target.playImmediately(atRate: rate)
                    continue
                }
                if stallSeconds >= 1, retriedInStall < 4, item.status == .readyToPlay {
                    retriedInStall += 1
                    target.playImmediately(atRate: rate)
                    continue
                }
                // 6 秒没往前走：以前这里直接 return（监控自杀 → 灰屏卡死，怎么重放都打不开），
                // 现在原地重挂 item 从当前进度接着播，并留足余量把重挂次数摊薄
                if stallSeconds >= 6 {
                    reloadLocalItem()
                    stallSeconds = 0
                    retriedInStall = 0
                    continue
                }
            }
        }
    }

    /// 跳到指定秒数：钳在 [0, duration-0.4]，NaN 兜底，原本在播则续播。
    /// 不钳的话快进到片尾会「播一秒就结束」，表现为点播放又自动暂停。
    func seek(to seconds: Double) {
        guard let cur = player, player.currentItem != nil else { return }
        // 0.12 秒内的重复跳转只认第一次：连着跳两次会让同一条音轨再起一路输出 = 双音轨
        let now = Date()
        guard now.timeIntervalSince(lastSeekAt) >= 0.12 else { return }
        lastSeekAt = now
        let duration = player.currentItem?.duration.seconds ?? 0
        var target = seconds
        if !target.isFinite {
            target = 0
        }
        if duration.isFinite && duration > 0 {
            let upper = Swift.max(duration - 0.4, 0)
            if target > upper {
                target = upper
            }
        }
        target = Swift.max(target, 0)
        let resume = cur.timeControlStatus == .playing || cachedPlayerTimeControlStatus == .playing
        // 音轨在装载时就掐过，跳转不再动它（播放中改音轨会让 AVPlayer 重准备一遍）；
        // 容差 seek：零容差在手表上要等精确到帧，拖动后会卡住一会儿
        player.seek(to: CMTime(seconds: target, preferredTimescale: 60000),
                    toleranceBefore: OfflineVideoPlayer.seekTolerance,
                    toleranceAfter: OfflineVideoPlayer.seekTolerance) { _ in
            if resume {
                let rate = effectivePlaybackRate > 0.05 ? effectivePlaybackRate : 1.0
                player.playImmediately(atRate: Float(rate))
            }
        }
    }

    /// 双击画面：左侧 1/4 竖向长条快退 10 秒、右侧 1/4 竖向长条快进 10 秒，中间不响应（与在线播放页同一套逻辑）。
    /// point 已按窗口（物理屏幕）宽高归一化到 0...1，全屏旋转后也仍按物理屏幕左右判定。
    func handleSkipDoubleTap(at point: CGPoint) {
        // 前进/后退只在暂停时可用，播放中双击不响应
        guard player != nil, player.timeControlStatus == .paused else { return }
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
        seek(by: isForward ? 10 : -10)
        showSkipHint(isForward: isForward)
    }

    /// 长按画面右侧区域（物理屏幕右侧 1/4 竖向长条，上下全高）：
    /// 播放中临时切 2 倍速，松手恢复设置里的倍速（与在线播放页同一套）。
    func handleLongPressFastForwardBegan(at point: CGPoint) {
        guard !isLongPressFastForwarding else { return }
        guard point.x.isFinite, point.x >= 0.75 else { return }
        guard let player, player.currentItem != nil, player.timeControlStatus != .paused else { return }
        isLongPressFastForwarding = true
        player.rate = 2.0
    }

    func handleLongPressFastForwardEnded() {
        guard isLongPressFastForwarding else { return }
        isLongPressFastForwarding = false
        if let player, player.timeControlStatus != .paused {
            player.rate = Float(playbackSpeed > 0.05 ? playbackSpeed : 1.0)
        }
    }

    /// 一闪而过的「±10 秒」提示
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

    /// 相对当前进度快进/快退：只有暂停时允许，播放中不响应
    func seek(by delta: Double) {
        guard player != nil, player.timeControlStatus == .paused else { return }
        let now = player.currentTime().seconds
        let base = now.isFinite ? now : 0
        seek(to: base + delta)
    }
}

struct DownloadsView_Previews: PreviewProvider {
    static var previews: some View {
        DownloadsView()
    }
}
