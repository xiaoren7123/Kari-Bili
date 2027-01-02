//
//
//  VideoDetailView.swift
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

import UIKit
import AVKit
import SwiftUI
import Combine
import EFQRCode
import DarockUI
import Alamofire
import SwiftyJSON
import MarqueeText
import AVFoundation
import DarockFoundation
import MobileCoreServices
import SDWebImageSwiftUI
#if os(watchOS)
import WatchKit
#endif

/// 给 NavigationLink 目标页单独取 dismiss：父页面自己的 @Environment(\.dismiss)
/// 弹掉的是整个视频详情，不是被推入的「更多」菜单页。
private struct DismissActionReader<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let content: (DismissAction) -> Content
    var body: some View { content(dismiss) }
}

/// 起播码率档位：手表屏小，长视频按 1080P 起播光等首包就要十几秒，统一降到 720P/480P
enum VideoPlayQuality {
    static var preferredQN: Int {
        let isLoggedIn = !(UserDefaults.standard.string(forKey: "SESSDATA") ?? "").isEmpty
        #if os(watchOS)
        return isLoggedIn ? 64 : 32
        #else
        return isLoggedIn ? 80 : 64
        #endif
    }

    /// 起播成功后回切的目标画质：手表登录 720P，游客 480P（B站 720P 以上要登录）
    static var restoreQN: Int { preferredQN }

    /// 解析失败/起播失败时逐级降档：先按默认档，再退到 32、16，换档后地址才会变
    /// duration：15 分钟以上的长视频直接压低一档起播（720P 在手表上光等首包就十几秒）
    static func qn(step: Int, duration: Double = 0) -> Int {
        let ladder: [Int]
        #if os(watchOS)
        if duration >= 15 * 60 {
            // 长视频：480P 起播，回切失败/换地址时先回到 480P（32）而不是直接掉 360P
            ladder = [32, 32, 16]
        } else {
            ladder = [preferredQN, 32, 16]
        }
        #else
        if duration >= 15 * 60 {
            ladder = [64, 64, 32]
        } else {
            ladder = [preferredQN, 64, 32, 16]
        }
        #endif
        return ladder[Swift.min(Swift.max(step, 0), ladder.count - 1)]
    }
}

private let videoParseUserAgent = "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"

private func makeVideoParseRequestHeaders() -> HTTPHeaders {
    [
        "User-Agent": videoParseUserAgent,
        "Accept": "application/json, text/plain, */*"
    ]
}

private func officialPlayURLRequestString(bvid: String, cid: Int64, qn: Int, usesHTML5: Bool) -> String {
    if usesHTML5 {
        return "https://api.bilibili.com/x/player/playurl?platform=html5&high_quality=1&fnval=1&bvid=\(bvid)&cid=\(cid)&qn=64"
    }
    return "https://api.bilibili.com/x/player/playurl?bvid=\(bvid)&cid=\(cid)&qn=\(qn)"
}

private func cleanVideoPlayURL(_ raw: String) -> String? {
    let value = raw
        .replacingOccurrences(of: "\\u0026", with: "&")
        .replacingOccurrences(of: "&amp;", with: "&")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    guard VideoPlaybackURL.parse(value) != nil else { return nil }
    return value
}

private func officialPlayURLFromResponse(_ respJson: JSON) -> String? {
    if let playUrl = respJson["data"]["durl"][0]["url"].string,
       let cleaned = cleanVideoPlayURL(playUrl) {
        return cleaned
    }
    if let backupUrl = respJson["data"]["durl"][0]["backup_url"][0].string,
       let cleaned = cleanVideoPlayURL(backupUrl) {
        return cleaned
    }
    return nil
}

private func videoParseRequestURL(source: VideoParseSource, bvid: String, pageIndex: Int) -> String? {
    let page = max(0, pageIndex)
    let innerURL = page > 0
        ? "https://www.bilibili.com/video/\(bvid)?p=\(page + 1)"
        : "https://www.bilibili.com/video/\(bvid)"
    guard let encoded = innerURL.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
    switch source {
    case .kipfel:
        // 主线 api.kipfel.link 会被 Cloudflare 验证拦下，改用文档里的备用域名
        return "https://api.kipfel.vrchat.org.cn/v1/vrc-json?url=\(encoded)"
    case .bugpk:
        return "https://api.bugpk.com/api/bilibili?url=\(encoded)"
    case .mir6:
        return "https://api.mir6.com/api/bzjiexi?url=\(encoded)"
    case .official, .officialHTML5:
        return nil
    }
}

private func videoParseExtractPlayURL(from respJson: JSON, source: VideoParseSource, pageIndex: Int) -> String? {
    switch source {
    case .kipfel:
        let data = respJson["data"]
        let candidates: [String?] = [
            data["content"]["play_url"].string,
            data["play_url"].string,
            data["url"].string,
            respJson["content"]["play_url"].string,
            respJson["play_url"].string,
            respJson["url"].string
        ]
        return candidates.compactMap { $0 }.compactMap { cleanVideoPlayURL($0) }.first
    case .bugpk:
        let data = respJson["data"]
        if let videos = data["videos"].array, !videos.isEmpty {
            if let matched = videos.first(where: { $0["index"].int == pageIndex + 1 }),
               let url = matched["url"].string ?? matched["play_url"].string,
               let cleaned = cleanVideoPlayURL(url) {
                return cleaned
            }
            if videos.indices.contains(pageIndex) {
                let item = videos[pageIndex]
                if let url = item["url"].string ?? item["play_url"].string,
                   let cleaned = cleanVideoPlayURL(url) {
                    return cleaned
                }
            }
            if let url = videos.first?["url"].string,
               let cleaned = cleanVideoPlayURL(url) {
                return cleaned
            }
        }
        let candidates: [String?] = [
            data["url"].string,
            data["video_url"].string,
            data["play_url"].string,
            respJson["url"].string
        ]
        return candidates.compactMap { $0 }.compactMap { cleanVideoPlayURL($0) }.first
    case .mir6:
        guard pageIndex == 0 else { return nil }
        let data = respJson["data"]
        if let first = data.array?.first {
            let candidates: [String?] = [
                first["video_url"].string,
                first["url"].string,
                first["play_url"].string
            ]
            if let found = candidates.compactMap({ $0 }).compactMap({ cleanVideoPlayURL($0) }).first {
                return found
            }
        }
        let candidates: [String?] = [
            data["video_url"].string,
            data["url"].string,
            respJson["video_url"].string,
            respJson["url"].string
        ]
        return candidates.compactMap { $0 }.compactMap { cleanVideoPlayURL($0) }.first
    case .official, .officialHTML5:
        return nil
    }
}

private func requestParsedVideoPlayURL(source: VideoParseSource, bvid: String, pageIndex: Int, headers: HTTPHeaders, completion: @escaping (String?, String?) -> Void) {
    if source == .mir6, pageIndex > 0 {
        completion(nil, "\(source.displayName)暂不支持分P，请切换其他解析源")
        return
    }
    guard let requestURL = videoParseRequestURL(source: source, bvid: bvid, pageIndex: pageIndex) else {
        completion(nil, "\(source.displayName)解析地址无效")
        return
    }
    requestJSON(requestURL, headers: headers) { respJson, isSuccess in
        if isSuccess {
            if let playURL = videoParseExtractPlayURL(from: respJson, source: source, pageIndex: pageIndex) {
                completion(playURL, nil)
            } else {
                completion(nil, "\(source.displayName)解析失败（无播放地址）")
            }
        } else {
            completion(nil, "\(source.displayName)解析服务不可用")
        }
    }
}

struct VideoDetailView: View {
    @State private var videoDetails: [String: String]
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.kariSwipeGuard) private var swipeGuard
    @AppStorage("DedeUserID") private var dedeUserID = ""
    @AppStorage("DedeUserID__ckMd5") private var dedeUserID__ckMd5 = ""
    @AppStorage("SESSDATA") private var sessdata = ""
    @AppStorage("bili_jct") private var biliJct = ""
    @AppStorage("VideoGetterSource") private var videoGetterSource = "official"
    @AppStorage("IsDanmakuEnabled") private var isDanmakuEnabled = true
    @AppStorage("IsUseExtHaptic") private var isUseExtHaptic = true
    #if os(watchOS)
    @AppStorage("RecordHistoryTime") private var recordHistoryTime = "into"
    @State private var isLoading = false
    #else
    @State private var isDecoded = false
    #endif
    @State private var isLiked = false
    @State private var isCoined = false
    @State private var isFavoured = false
    @State private var isTripleActionRunning = false
    @StateObject private var triplePressState = TriplePressState()
    @State private var isCoinViewPresented = false
    @State private var videoPages = [[String: String]]()
    @State private var goodVideos = [[String: String]]()
    @State private var owner = [String: String]()
    @State private var stat = [String: String]()
    @State private var honors = [String]()
    @State private var tags = [String]()
    @State private var subTitles = [[String: String]]()
    @State private var ownerFansCount: Int64 = 0
    @State private var nowPlayingCount = "0"
    @State private var publishTime = ""
    @State private var videoDesc = ""
    @State private var backgroundPicOpacity = 0.0
    @State private var mainVerticalTabViewSelection = 1
    /// 分 P 下载页当前是否真的显示在竖向分页里（由页面自身按坐标判定，避免 selection 绑定不同步）
    @State private var isWatchPartPageActive = false
    /// 手表外层分页：1 视频 / 2 评论 / 3 相关推荐，用来切顶部标题
    @State private var watchDetailPageSelection = 1
    /// 相关推荐点开的那条：改成程序化跳转（卡片自己判定「点了」还是「划了」）
    @State private var relatedOpeningVideo: [String: String]? = nil
    /// commentDeleteSwipeClose：评论行此刻是否挂在删除态（决定要不要在分页之上铺捕获层）
    @State private var videoPartShouldShowDownloadTip = false
    @State private var isCoverImageViewPresented = false
    /// 作者主页改用程序化跳转，滑动时误触按钮可以直接拦下
    @State private var isWatchAuthorDetailPresented = false
    @State private var tagText = ""
    @State private var isFavoriteChoosePresented = false
    @State private var tagDisplayedNum = 0
    @State private var currentDetailSelection = 1
    @State private var playingPageIndex = 0
    @State private var videoLink = ""
    /// 每解析出一份新播放地址就 +1：地址字符串可能与上一条相同，播放器靠它知道「解析完了」
    @State private var playResolveToken = 0
    @State private var videoBvid = ""
    @State private var videoCID: Int64 = 0
    @State private var isDescSelectPresented = false
    /// 码率降档档位：0 默认、1 退一档、2 退到底
    @State private var playResolveStep = 0
    /// 已经尝试过回切高画质，避免降档/回切反复
    @State private var hasTriedRestoreQuality = false
    /// 回切画质时临时钉住的码率档：长视频按 duration 会一直算成 480P，需要显式钉成 720P
    @State private var forcedPlayQN: Int? = nil
    /// 视频时长（秒）：长视频起播要走低码率档，别拿 720P 去等首包（两平台都要用）
    @State private var videoDurationSeconds: Double = 0

    /// initialWatchPage：手表端外层分页的初始位置（1 视频 / 2 评论 / 3 相关推荐）
    /// 动态里点评论时直接落在评论页，不再先停在视频页
    init(videoDetails: [String: String], initialWatchPage: Int = 1) {
        _videoDetails = State(initialValue: videoDetails)
        _watchDetailPageSelection = State(initialValue: initialWatchPage)
    }

    #if !os(watchOS)
    @State private var isMoreMenuPresented = false
    @State private var isDownloadPresented = false
    @State private var shouldPausePlayer = false
    @State private var danmakuSendCache = ""
    @State private var danmakuSendColor = Color(hex: 0xFFFFFF)
    @State private var currentPlayTime = 0.0
    @State private var danmakuSendFontSize = 25
    @State private var danmakuSendMode = 1
    @State private var willEnterGoodVideo = false
    @FocusState private var isEditingDanmaku: Bool
    #else
    @State private var isVideoPlayerPresented = false
    /// 提前解析好的播放地址：进详情页就取一份，点播放直接用，省掉两次接口往返
    @State private var prefetchedPlayLink = ""
    @State private var prefetchedPlayCID: Int64 = 0
    @State private var prefetchedPlayAt = Date.distantPast
    @State private var isPrefetchingPlayLink = false
    @State private var continueQr: CGImage?
    @State private var isFirstLoaded = false
    #endif
    var body: some View {
        Group {
            #if !os(watchOS)
            otherOSMainView
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(action: {
                            isMoreMenuPresented = true
                        }, label: {
                            Image(systemName: "ellipsis")
                        })
                    }
                }
                .sheet(isPresented: $isMoreMenuPresented) { videoContextActionMenuView() }
                .userActivity("com.darock.DarockBili.video-play", element: videoDetails) { url, activity in // swiftlint:disable:this unused_closure_parameter
                    activity.addUserInfoEntries(from: videoDetails)
                }
            #else
            watchMainView
            #endif
        }
        // 三档标题对应三页：视频 / 评论 / 相关推荐（最右边那页原来也显示「视频」）
        .navigationTitle(Text(watchDetailPageSelection == 2 ? "评论"
                          : (watchDetailPageSelection == 3 ? "相关推荐" : "Video")))
        .navigationBarTitleDisplayMode(.inline)
        // 翻页时通知评论区：呼出的删除态要自动收回（动画在评论区那边）
        .onChange(of: watchDetailPageSelection) {
            NotificationCenter.default.post(name: .kariWatchPageChanged, object: nil)
        }
        .scrollDismissesKeyboard(.immediately)
        .onAppear {
            #if !os(watchOS)
            if isDecoded { return } // After user enter a new video then exit, this onAppear method will be re-call
            #else
            if isFirstLoaded { return }
            #endif
            
            let headers: HTTPHeaders = [
                "cookie": "SESSDATA=\(sessdata); buvid3=\(globalBuvid3); buvid4=\(globalBuvid4)",
                "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
            ]
            requestJSON("https://api.bilibili.com/x/web-interface/archive/has/like?bvid=\(videoDetails["BV"]!)", headers: headers) { respJson, isSuccess in
                if isSuccess {
                    if respJson["data"].int ?? 0 == 1 {
                        isLiked = true
                    }
                }
            }
            requestJSON("https://api.bilibili.com/x/web-interface/archive/coins?bvid=\(videoDetails["BV"]!)", headers: headers) { respJson, isSuccess in
                if isSuccess {
                    if respJson["data"]["multiply"].int ?? 0 != 0 {
                        isCoined = true
                    }
                }
            }
            requestJSON("https://api.bilibili.com/x/v2/fav/video/favoured?aid=\(videoDetails["BV"]!)", headers: headers) { respJson, isSuccess in
                if isSuccess {
                    if respJson["data"]["favoured"].bool ?? false == true {
                        isFavoured = true
                    }
                }
            }
            
            requestJSON("https://api.bilibili.com/x/web-interface/archive/related?bvid=\(videoDetails["BV"]!)", headers: headers) { respJson, isSuccess in
                if isSuccess {
                    let datas = respJson["data"]
                    for data in datas {
                        if data.1["bvid"].string == nil {
                            return
                        }
                        goodVideos.append(["Pic": data.1["pic"].string ?? "E", "Title": data.1["title"].string ?? "[加载失败]", "BV": data.1["bvid"].string!, "UP": data.1["owner"]["name"].string ?? "[加载失败]", "View": String(data.1["stat"]["view"].int ?? -1), "Danmaku": String(data.1["stat"]["danmaku"].int ?? -1)])
                    }
                }
            }
            requestJSON("https://api.bilibili.com/x/web-interface/view?bvid=\(videoDetails["BV"]!)", headers: headers) { respJson, isSuccess in
                if isSuccess {
                    if !CheckBApiError(from: respJson) { return }
                    videoDetails.updateValue(respJson["data"]["title"].string ?? "[加载失败]", forKey: "Title")
                    videoDetails.updateValue(String(respJson["data"]["stat"]["view"].int ?? 0), forKey: "View")
                    videoDetails.updateValue(String(respJson["data"]["stat"]["danmaku"].int ?? 0), forKey: "Danmaku")
                    
                    owner = ["Name": respJson["data"]["owner"]["name"].string ?? "[加载失败]", "Face": respJson["data"]["owner"]["face"].string ?? "E", "ID": String(respJson["data"]["owner"]["mid"].int64 ?? -1)]
                    stat = ["Like": String(respJson["data"]["stat"]["like"].int ?? -1), "Coin": String(respJson["data"]["stat"]["coin"].int ?? -1), "Favorite": String(respJson["data"]["stat"]["favorite"].int ?? -1)]
                    videoDesc = respJson["data"]["desc"].string ?? "[加载失败]".replacingOccurrences(of: "\\n", with: "\n")

                    // Publish time calculation
                    let df = DateFormatter()
                    df.dateFormat = "yyyy-MM-dd HH:mm:ss"
                    let pubTimestamp = respJson["data"]["pubdate"].int ?? 1
                    publishTime = df.string(from: Date(timeIntervalSince1970: Double(pubTimestamp)))
                    
                    for _ in 1...4 {
                        honors.append("")
                    }
                    for honor in respJson["data"]["honor_reply"]["honor"] {
                        // 数组只有 4 个位置，原来写成 <= endIndex，遇到第 5 种荣誉就下标越界崩溃（点卡片直接打不开）
                        let typeIndex = (honor.1["type"].int ?? 0) - 1
                        if typeIndex >= 0 && typeIndex < honors.count {
                            honors[typeIndex] = honor.1["desc"].string ?? "[加载失败]"
                        }
                    }
                    for page in respJson["data"]["pages"] {
                        videoPages.append(["CID": String(page.1["cid"].int64 ?? 0), "Index": String(page.1["page"].int ?? 0), "Title": page.1["part"].string ?? "[加载失败]"])
                    }
                    // 时长：长视频起播直接压低码率档，不等卡住再降
                    if let dur = respJson["data"]["duration"].int, dur > 0 {
                        videoDurationSeconds = Double(dur)
                    }
                    #if os(watchOS)
                    if let firstCID = respJson["data"]["pages"][0]["cid"].int64, firstCID > 0 {
                        prefetchPlayLink(cid: Int64(firstCID))
                    }
                    #endif
                    if let mid = respJson["data"]["owner"]["mid"].int {
                        requestJSON("https://api.bilibili.com/x/relation/stat?vmid=\(mid)", headers: headers) { respJson, isSuccess in
                            if isSuccess {
                                ownerFansCount = respJson["data"]["follower"].int64 ?? -1
                            }
                        }
                    }
                    if let cid = respJson["data"]["pages"][0]["cid"].int64 {
                        requestJSON("https://api.bilibili.com/x/player/online/total?bvid=\(videoDetails["BV"]!)&cid=\(cid)", headers: headers) { respJson, isSuccess in
                            if isSuccess {
                                nowPlayingCount = respJson["data"]["total"].string ?? "[加载失败]"
                            }
                        }
                        requestJSON("https://api.bilibili.com/x/player/v2?bvid=\(videoDetails["BV"]!)&cid=\(cid)", headers: headers) { respJson, isSuccess in
                            if isSuccess {
                                if let subTitleUrl = respJson["data"]["subtitle"]["subtitles"][0]["subtitle_url"].string {
                                    requestJSON(subTitleUrl) { respJson, isSuccess in
                                        if isSuccess {
                                            let subTitles = respJson["body"]
                                            for subTitle in subTitles {
                                                guard let from = subTitle.1["from"].double,
                                                      let to = subTitle.1["to"].double,
                                                      let content = subTitle.1["content"].string else { continue }
                                                self.subTitles.append(["Start": String(from), "End": String(to), "Content": content])
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            requestJSON("https://api.bilibili.com/x/tag/archive/tags?bvid=\(videoDetails["BV"]!)", headers: headers) { respJson, isSuccess in
                if isSuccess {
                    for tag in respJson["data"] {
                        tags.append(tag.1["tag_name"].string ?? "[加载失败]")
                    }
                }
            }
            
            if videoDetails["Title"]!.contains("<em class=\"keyword\">") {
                videoDetails["Title"] = "\(String(videoDetails["Title"]!.hasPrefix("<em class=\"keyword\">") ? "" : (videoDetails["Title"]!.split(separator: "<em class=\"keyword\">")[0])))\(String(videoDetails["Title"]!.split(separator: "<em class=\"keyword\">")[videoDetails["Title"]!.hasPrefix("<em class=\"keyword\">") ? 0 : 1].split(separator: "</em>")[0]))\(String(videoDetails["Title"]!.hasSuffix("</em>") ? "" : videoDetails["Title"]!.split(separator: "</em>")[1]))"
            }
            
            #if !os(watchOS)
            decodeVideo()
            #else
            if recordHistoryTime == "into" {
                AF.request("https://api.bilibili.com/x/click-interface/web/heartbeat", method: .post, parameters: ["bvid": videoDetails["BV"]!, "mid": dedeUserID, "type": 3, "dt": 2, "play_type": 2, "csrf": biliJct], headers: headers).response { _ in }
            }
            
            isFirstLoaded = true
            // 新视频重新从默认码率开始
            playResolveStep = 0
            hasTriedRestoreQuality = false
            forcedPlayQN = nil
            #endif
        }
    }
    
    /// 分 P 下载/选择页（视频页内的第 3 个竖页）：这一页不属于外层「视频/评论/相关推荐」三页，
    /// 要禁用横向翻页并隐藏底部三个圆点
    private var isWatchPartDownloadPage: Bool {
        watchDetailPageSelection == 1 && isWatchPartPageActive && videoPages.count > 1
    }

    @ViewBuilder var watchMainView: some View {
        #if os(watchOS)
        // 分页换成自己写的横向翻页器：watchOS 的分页 TabView 会把页内 ScrollView / List 的
        // 手指拖动一起接管，实机表现是评论页、相关推荐页手指都滑不动（只能先点一下再用表冠）。
        // 这里只接「明显横向」的拖动来翻页，纵向完全不拦，页内列表的手指滚动才能回来。
        KariWatchPager(selection: $watchDetailPageSelection,
                       pageCount: goodVideos.count != 0 ? 3 : 2,
                       allowsHorizontalPaging: !isWatchPartDownloadPage,
                       showsPageDots: !isWatchPartDownloadPage) {
            ZStack {
                Group {
                    TabView(selection: $mainVerticalTabViewSelection) {
                        watchDetailFirstPage
                            .wrapIf({ if #unavailable(watchOS 26) { true } else { false } }()) { content in
                                // The bottomBar of this view in watchOS older than 26.0 is placed at a place
                                // higher than expected, we have to add an offset manually.
                                content
                                    .offset(y: 16)
                            }
                            .toolbar {
                                // 三页现在同时挂在一层里，别的页的工具栏会一起注册到导航栏上，
                                // 所以按当前页把它们藏起来，右上角才不会同时冒出两个按钮
                                if watchDetailPageSelection == 1 {
                                ToolbarItem(placement: .topBarTrailing) {
                                    NavigationLink(destination: {
                                        DismissActionReader { dismiss in
                                            videoContextActionMenuView(dismissAction: { dismiss() })
                                        }
                                    }, label: {
                                        Image(systemName: "ellipsis")
                                    })
                                }
                                ToolbarItemGroup(placement: .bottomBar) {
                                    Button(action: {
                                        isLoading = true
                                        decodeVideo(isAudio: true)
                                    }, label: {
                                        Image(systemName: "waveform")
                                    })
                                    if videoPages.count <= 1 {
                                        Button(action: {
                                            isLoading = true
                                            decodeVideo()
                                        }, label: {
                                            Image(systemName: "play.fill")
                                        })
                                        
                                    } else {
                                        Button(action: {
                                            mainVerticalTabViewSelection = 3
                                        }, label: {
                                            Image(systemName: "rectangle.stack")
                                        })
                                    }
                                }
                                }
                            }
                            .tag(1)
                        watchDetailSecondPage
                            .tag(2)
                        if videoPages.count > 1 {
                            DetailViewVideoPartPageBase(videoDetails: $videoDetails, videoPages: $videoPages, isLoading: $isLoading, videoPartShouldShowDownloadTip: $videoPartShouldShowDownloadTip, isPartPageActive: $isWatchPartPageActive)
                                .tag(3)
                        }
                    }
                    .tabViewStyle(.verticalPage)
                    .coordinateSpace(.named("KariWatchDetailVerticalPages"))
                }
                .blur(radius: isLoading ? 14 : 0)
                if isLoading {
                    Text("Video.analyzing")
                        .font(.title2)
                        .bold()
                }
            }
            .sheet(isPresented: $isVideoPlayerPresented, content: {
                VideoPlayerView(videoDetails: $videoDetails, videoLink: $videoLink, videoBvid: $videoBvid, videoCID: $videoCID, onRelink: { invalidatePrefetchedPlayLink(); decodeVideo() }, onRestoreQuality: { restorePreferredQuality() }, playResolveToken: playResolveToken)
                    .toolbar(.hidden)
            })
            .containerBackground(for: .navigation) {
                if !isInLowBatteryMode {
                    ZStack {
                        WebImage(url: URL(string: videoDetails["Pic"]!))
                            .onSuccess { _, _, _ in
                                backgroundPicOpacity = 1.0
                            }
                            .resizable()
                            .blur(radius: 20)
                            .opacity(backgroundPicOpacity)
                            .animation(.easeOut(duration: 1.2), value: backgroundPicOpacity)
                        Color.black
                            .opacity(0.4)
                    }
                }
            }
        } page2: {
            CommentsView(oid: String(videoDetails["BV"]!.dropFirst().dropFirst()),
                         showsComposeToolbar: watchDetailPageSelection == 2)
                .containerBackground(for: .navigation) {
                    ZStack {
                        WebImage(url: URL(string: videoDetails["Pic"]!))
                            .resizable()
                            .blur(radius: 20)
                        Color.black
                            .opacity(0.4)
                    }
                }
        } page3: {
            if goodVideos.count != 0 {
                // 用 ScrollView + LazyVStack，跟评论页同一个容器：原生 List 在自建横向翻页器里
                // 会把手表的页内手指拖动交给行/表自身的触摸处理，翻页和列表滚动都容易抢死
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(0...goodVideos.count - 1, id: \.self) { i in
                            RelatedVideoGlassCard(video: goodVideos[i]) {
                                relatedOpeningVideo = goodVideos[i]
                            }
                        }
                    }
                    .padding(.horizontal, 4)
                }
                .scrollIndicators(.hidden)
                .navigationDestination(item: $relatedOpeningVideo) { video in
                    VideoDetailView(videoDetails: video)
                        .id(video["BV"] ?? video["Title"] ?? "related-video")
                }
                // 空闲时只挂当前页，第一页不在了，相关推荐页要自己带上同一张模糊封面底，
                // 不然这页会掉成纯黑底
                .containerBackground(for: .navigation) {
                    if !isInLowBatteryMode {
                        ZStack {
                            WebImage(url: URL(string: videoDetails["Pic"]!))
                                .resizable()
                                .blur(radius: 20)
                            Color.black
                                .opacity(0.4)
                        }
                    }
                }
            }
        }
        .accentColor(.white)
        .animation(.smooth, value: isLoading)
        // deleteV3：分页上不再挂同时手势，也不再为删除态维护一个标志位。
        // 以前这里每来一个滑动采样就发一次「收起」通知，评论行一条条醒来处理，
        // 删除态收起后整页滑动发涩/划不动就是这么来的。
        // 现在收起只走两条路：点卡片，或者翻页（.kariWatchPageChanged），都不碰滚动手势
        #endif
    }
    @ViewBuilder var otherOSMainView: some View {
        #if !os(watchOS)
        VStack {
            if isDecoded {
                VideoPlayerView(videoDetails: $videoDetails, isDanmakuEnabled: $isDanmakuEnabled, videoLink: $videoLink, videoBvid: $videoBvid, videoCID: $videoCID, shouldPause: $shouldPausePlayer, currentPlayTime: $currentPlayTime, willEnterGoodVideo: $willEnterGoodVideo)
                    .frame(height: 240)
            } else {
                Rectangle()
                    .frame(height: 240)
                    .redacted(reason: .placeholder)
                    .accessibilityIdentifier("VideoNotLoadPlaceholder")
            }
            HStack {
                Spacer()
                TextField("发送弹幕", text: $danmakuSendCache) {
                    let headers: HTTPHeaders = [
                        "cookie": "SESSDATA=\(sessdata); buvid3=\(globalBuvid3); buvid4=\(globalBuvid4)",
                        "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
                    ]
                    AF.request("https://api.bilibili.com/x/v2/dm/post", method: .post, parameters: ["type": 1, "oid": videoCID, "msg": danmakuSendCache, "bvid": videoDetails["BV"]!, "progress": Int(currentPlayTime * 1000), "color": { () -> Int in
                        var red: CGFloat = 0
                        var green: CGFloat = 0
                        var blue: CGFloat = 0
                        var alpha: CGFloat = 0
                        UIColor(danmakuSendColor).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
                        return (Int(red * 255) << 16) + (Int(green * 255) << 8) + Int(blue * 255)
                    }(), "fontsize": danmakuSendFontSize, "pool": 0, "mode": danmakuSendMode, "rnd": Date.now.timeStamp * 1000000, "csrf": biliJct], headers: headers).response { response in // swiftlint:disable:this collection_alignment
                        danmakuSendCache = ""
                    }
                }
                .textFieldStyle(.roundedBorder)
                .submitLabel(.send)
                .focused($isEditingDanmaku)
                .toolbar {
                    ToolbarItemGroup(placement: .keyboard) {
                        ColorPicker("颜色", selection: $danmakuSendColor)
                        Picker("字号", selection: $danmakuSendFontSize) {
                            Text("极小").tag(12)
                            Text("超小").tag(16)
                            Text("小").tag(18)
                            Text("标准").tag(25)
                            Text("大").tag(36)
                            Text("超大").tag(45)
                            Text("极大").tag(64)
                        }
                        Picker("模式", selection: $danmakuSendMode) {
                            Text("普通").tag(1)
                            Text("顶部").tag(5)
                            Text("底部").tag(4)
                        }
                    }
                }
                .frame(width: isEditingDanmaku ? nil : 90)
                .animation(.easeOut(duration: 0.2), value: isEditingDanmaku)
                Button(action: {
                    isDanmakuEnabled.toggle()
                }, label: {
                    Text(isDanmakuEnabled ? "" : "")
                        .font(.custom("bilibili", size: 28))
                        .foregroundColor(isDanmakuEnabled ? .accentColor : .gray)
                })
            }
            .padding(.horizontal)
            VStack {
                Picker("", selection: $currentDetailSelection) {
                    Text("详情").tag(1)
                    Text("评论").tag(2)
                    if goodVideos.count != 0 {
                        Text("推荐").tag(3)
                    }
                }
                .accessibilityIdentifier("DetailSelectionPicker")
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .onChange(of: currentDetailSelection) {
                    if isUseExtHaptic {
                        playHaptic(sharpness: 0.05, intensity: 0.5)
                    }
                }
                if currentDetailSelection == 1 {
                    ScrollView {
                        VStack {
                            HStack {
                                if honors.count >= 4 {
                                    if honors[3] != "" {
                                        HStack {
                                            Image(systemName: "flame.fill")
                                            Text("Video.trending")
                                        }
                                        .font(.system(size: 11))
                                        .foregroundColor(.red)
                                        .padding(5)
                                        .background {
                                            Capsule()
                                                .fill(.white)
                                                .opacity(0.3)
                                        }
                                    }
                                }
                                MarqueeText(text: videoDetails["Title"]!, font: .systemFont(ofSize: 18, weight: .bold), leftFade: 5, rightFade: 5, startDelay: 1.5)
                                    .padding(.horizontal, 10)
                            }
                            Spacer()
                                .frame(height: 20)
                            if owner["ID"] != nil {
                                NavigationLink(destination: { UserDetailView(uid: owner["ID"]!) }, label: {
                                    HStack {
                                        WebImage(url: URL(string: owner["Face"]!))
                                            .resizable()
                                            .placeholder {
                                                Circle()
                                                    .frame(width: 40, height: 40)
                                                    .redacted(reason: .placeholder)
                                            }
                                            .clipShape(Circle())
                                            .frame(width: 40, height: 40)
                                        VStack {
                                            HStack {
                                                Text(owner["Name"]!)
                                                    .font(.system(size: 16, weight: .bold))
                                                    .lineLimit(1)
                                                    .minimumScaleFactor(0.1)
                                                    .foregroundColor(colorScheme == .dark ? .white : .black)
                                                Spacer()
                                            }
                                            HStack {
                                                Text("\(String(ownerFansCount).shorter()) 粉丝")
                                                    .font(.system(size: 11))
                                                    .lineLimit(1)
                                                    .foregroundColor(.gray)
                                                Spacer()
                                            }
                                        }
                                        Spacer()
                                    }
                                    .padding(5)
                                    .background(Color.gray.opacity(0.35))
                                    .cornerRadius(12)
                                })
                                .accessibilityIdentifier("OwnerDetailButton")
                                .onDrag {
                                    playHaptic(sharpness: 0.05, intensity: 0.5)
                                    let itemData = try? NSKeyedArchiver.archivedData(withRootObject: owner, requiringSecureCoding: false)
                                    let provider = NSItemProvider(item: itemData as NSSecureCoding?, typeIdentifier: UTType.data.identifier)
                                    return provider
                                }
                            }
                            VStack {
                                HStack {
                                    Button(action: {
                                        let headers: HTTPHeaders = [
                                            "cookie": "SESSDATA=\(sessdata); bili_jct=\(biliJct); DedeUserID=\(dedeUserID); DedeUserID__ckMd5=\(dedeUserID__ckMd5); buvid3=\(globalBuvid3); buvid4=\(globalBuvid4)",
                                            "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
                                        ]
                                        AF.request("https://api.bilibili.com/x/web-interface/archive/like", method: .post, parameters: ["bvid": videoDetails["BV"]!, "like": isLiked ? 2 : 1, "eab_x": 2, "ramval": 0, "source": "web_normal", "ga": 1, "csrf": biliJct], encoding: URLEncoding.httpBody, headers: headers).response { response in
                                            DispatchQueue.main.async {
                                                guard let data = response.data, let json = try? JSON(data: data), json["code"].int == 0 else {
                                                    if let data = response.data, let json = try? JSON(data: data) {
                                                        _ = CheckBApiError(from: json)
                                                    } else {
                                                        tipWithText("操作失败", symbol: "xmark.circle.fill")
                                                    }
                                                    return
                                                }
                                                if isLiked {
                                                    tipWithText(String(localized: "Video.action.canceled"), symbol: "checkmark.circle.fill")
                                                } else {
                                                    tipWithText(String(localized: "Video.action.liked"), symbol: "checkmark.circle.fill")
                                                }
                                                adjustStat("Like", by: isLiked ? -1 : 1)
                                                isLiked.toggle()
                                            }
                                        }
                                    }, label: {
                                        ZStack {
                                            RoundedRectangle(cornerRadius: 12)
                                                .foregroundStyle(isLiked ? Color(hex: 0xfa678e) : Color.gray.opacity(0.35))
                                            VStack {
                                                Text(isLiked ? "" : "")
                                                    .font(.custom("bilibili", size: 20))
                                                    .foregroundColor(isLiked ? .white : (colorScheme == .dark ? .white : .black))
                                                Text(stat["Like"]?.shorter() ?? "")
                                                    .font(.system(size: 11))
                                                    .foregroundColor(isLiked ? .white : (colorScheme == .dark ? .white : .black))
                                                    .opacity(isLiked ? 1 : 0.6)
                                                    .minimumScaleFactor(0.1)
                                                    .scaledToFit()
                                            }
                                            .padding(.vertical, 5)
                                        }
                                    })
                                    .onDrag {
                                        playHaptic(sharpness: 0.05, intensity: 0.5)
                                        let itemData = try? NSKeyedArchiver.archivedData(withRootObject: ["VideoAction": "Like"], requiringSecureCoding: false)
                                        let provider = NSItemProvider(item: itemData as NSSecureCoding?, typeIdentifier: UTType.data.identifier)
                                        return provider
                                    }
                                    Button(action: {
                                        if !isCoined {
                                            isCoinViewPresented = true
                                        } else {
                                            tipWithText("不能取消投币", symbol: "checkmark.circle.fill")
                                        }
                                    }, label: {
                                        ZStack {
                                            RoundedRectangle(cornerRadius: 12)
                                                .foregroundStyle(isCoined ? Color(hex: 0xfa678e) : Color.gray.opacity(0.35))
                                            VStack {
                                                Text(isCoined ? "" : "")
                                                    .font(.custom("bilibili", size: 20))
                                                    .foregroundColor(isCoined ? .white : (colorScheme == .dark ? .white : .black))
                                                Text(stat["Coin"]?.shorter() ?? "")
                                                    .font(.system(size: 11))
                                                    .foregroundColor(isCoined ? .white : (colorScheme == .dark ? .white : .black))
                                                    .opacity(isCoined ? 1 : 0.6)
                                                    .minimumScaleFactor(0.1)
                                                    .scaledToFit()
                                            }
                                            .padding(.vertical, 5)
                                        }
                                    })
                                    .sheet(isPresented: $isCoinViewPresented, content: {
                                        VideoThrowCoinView(bvid: videoDetails["BV"]!, isCoined: $isCoined, stat: $stat)
                                            .presentationDetents([.medium])
                                    })
                                    .onDrag {
                                        playHaptic(sharpness: 0.05, intensity: 0.5)
                                        let itemData = try? NSKeyedArchiver.archivedData(withRootObject: ["VideoAction": "Coin"], requiringSecureCoding: false)
                                        let provider = NSItemProvider(item: itemData as NSSecureCoding?, typeIdentifier: UTType.data.identifier)
                                        return provider
                                    }
                                    Button(action: {
                                        isFavoriteChoosePresented = true
                                    }, label: {
                                        ZStack {
                                            RoundedRectangle(cornerRadius: 12)
                                                .foregroundStyle(isFavoured ? Color(hex: 0xfa678e) : Color.gray.opacity(0.35))
                                            VStack {
                                                Text(isFavoured ? "" : "")
                                                    .font(.custom("bilibili", size: 20))
                                                    .foregroundColor(isFavoured ? .white : (colorScheme == .dark ? .white : .black))
                                                Text(stat["Favorite"]?.shorter() ?? "")
                                                    .font(.system(size: 11))
                                                    .foregroundColor(isFavoured ? .white : (colorScheme == .dark ? .white : .black))
                                                    .opacity(isFavoured ? 1 : 0.6)
                                                    .minimumScaleFactor(0.1)
                                                    .scaledToFit()
                                            }
                                            .padding(.vertical, 5)
                                        }
                                    })
                                    .onDrag {
                                        playHaptic(sharpness: 0.05, intensity: 0.5)
                                        let itemData = try? NSKeyedArchiver.archivedData(withRootObject: ["VideoAction": "Favorite"], requiringSecureCoding: false)
                                        let provider = NSItemProvider(item: itemData as NSSecureCoding?, typeIdentifier: UTType.data.identifier)
                                        return provider
                                    }
                                }
                                .buttonBorderShape(.roundedRectangle(radius: 18))
                                .sheet(isPresented: $isFavoriteChoosePresented, content: { VideoFavoriteAddView(videoDetails: $videoDetails, isFavoured: $isFavoured, stat: $stat) })
                                if videoPages.count > 1 {
                                    ScrollView(.horizontal) {
                                        HStack {
                                            ForEach(0..<videoPages.count, id: \.self) { i in
                                                Button(action: {
                                                    let source = VideoParseSource.resolve(videoGetterSource)
                                                    if source.isOfficial {
                                                        let headers: HTTPHeaders = [
                                                            "cookie": "SESSDATA=\(sessdata); buvid3=\(globalBuvid3); buvid4=\(globalBuvid4)",
                                                            "User-Agent": videoParseUserAgent
                                                        ]
                                                        let cidString = videoPages[i]["CID"] ?? ""
                                                        let cid = Int64(cidString) ?? 0
                                                        videoCID = cid
                                                        let usesHTML5 = source == .officialHTML5
                                                        let requestURL = officialPlayURLRequestString(bvid: videoDetails["BV"]!, cid: cid, qn: playQN, usesHTML5: usesHTML5)
                                                        requestJSON(requestURL, headers: headers) { respJson, isSuccess in
                                                            if isSuccess {
                                                                if !CheckBApiError(from: respJson) {
                                                                    tipWithText("视频地址获取失败", symbol: "xmark.circle.fill")
                                                                    return
                                                                }
                                                                guard let playUrl = officialPlayURLFromResponse(respJson) else {
                                                                    tipWithText("视频地址获取失败（durl缺失）", symbol: "xmark.circle.fill")
                                                                    return
                                                                }
                                                                videoLink = playUrl
                                                                videoBvid = videoDetails["BV"]!
                                                                playingPageIndex = i
                                                            } else {
                                                                tipWithText("网络请求失败，可能被B站风控拦截", symbol: "xmark.circle.fill")
                                                            }
                                                        }
                                                    } else if source.isThirdParty {
                                                        requestParsedVideoPlayURL(source: source, bvid: videoDetails["BV"]!, pageIndex: i, headers: makeVideoParseRequestHeaders()) { playUrl, errorMessage in
                                                            if let playUrl {
                                                                videoLink = playUrl
                                                                videoBvid = videoDetails["BV"]!
                                                                // 分P信息可能还没回来：先清成 0，播放器会用 bvid 补查 CID，避免沿用上一个视频的弹幕
                                                                videoCID = (i < videoPages.count ? Int64(videoPages[i]["CID"] ?? "") : nil) ?? 0
                                                                playingPageIndex = i
                                                            } else {
                                                                tipWithText(errorMessage ?? "\(source.displayName)解析失败", symbol: "xmark.circle.fill")
                                                            }
                                                        }
                                                    }
                                                }, label: {
                                                    HStack {
                                                        VStack {
                                                            Text(String(i + 1))
                                                                .foregroundColor(playingPageIndex == i ? .accentColor : (colorScheme == .dark ? .white : .black))
                                                            Spacer()
                                                        }
                                                        Text(videoPages[i]["Title"]!)
                                                            .lineLimit(2)
                                                            .foregroundColor(playingPageIndex == i ? .accentColor : (colorScheme == .dark ? .white : .black))
                                                    }
                                                    .font(.system(size: 14))
                                                })
                                                .buttonStyle(.bordered)
                                                .frame(height: 60)
                                                .frame(maxWidth: 160)
                                            }
                                        }
                                    }
                                    .scrollIndicators(.never)
                                }
                                Group {
                                    VStack {
                                        // !!!: 不要为了本地化将此处字符串内插值进行类型转换
                                        HStack {
                                            Image(systemName: "text.word.spacing")
                                            Text("\(videoDetails["Danmaku"]!.shorter()) 弹幕")
                                            Spacer()
                                        }
                                        HStack {
                                            Image(systemName: "person.2")
                                            Text("\(nowPlayingCount) 人在看")
                                            Spacer()
                                        }
                                        HStack {
                                            Image(systemName: "play.circle")
                                            Text("\(videoDetails["View"]!.shorter()) 播放")
                                                .offset(x: 1)
                                            Spacer()
                                        }
                                        HStack {
                                            Image(systemName: "clock")
                                            Text("发布于 \(publishTime)")
                                            Spacer()
                                        }
                                        HStack {
                                            Image(systemName: "movieclapper")
                                            Text(videoDetails["BV"]!)
                                            Spacer()
                                        }
                                    }
                                    .font(.system(size: 11))
                                    .opacity(0.6)
                                    Spacer()
                                        .frame(height: 5)
                                    CopyableView(videoDesc) {
                                        HStack {
                                            Image(systemName: "info.circle")
                                            Text(videoDesc)
                                            Spacer()
                                        }
                                        .font(.system(size: 12))
                                        .opacity(0.65)
                                    }
                                    HStack {
                                        VStack {
                                            Image(systemName: "tag")
                                            Spacer()
                                        }
                                        Text(tagText)
                                        Spacer()
                                    }
                                    .font(.system(size: 12))
                                    .opacity(0.65)
                                    .onAppear {
                                        tagDisplayedNum = 0
                                        tagText = ""
                                        for text in tags {
                                            tagDisplayedNum += 1
                                            if tagDisplayedNum == tags.count {
                                                tagText += text
                                            } else {
                                                tagText += text + " / "
                                            }
                                        }
                                    }
                                }
                                .padding(.vertical, 3)
                                .padding(.horizontal, 10)
                            }
                        }
                        .padding()
                    }
                } else if currentDetailSelection == 2 {
                    CommentsView(oid: String(videoDetails["BV"]!.dropFirst().dropFirst()))
                } else if currentDetailSelection == 3 {
                    if goodVideos.count != 0 {
                        List {
                            ForEach(0...goodVideos.count - 1, id: \.self) { i in
                                VideoCard(goodVideos[i]) {
                                    willEnterGoodVideo = true
                                }
                            }
                        }
                    }
                }
            }
        }
        #endif
    }
    @ViewBuilder func videoContextActionMenuView(dismissAction: (() -> Void)? = nil) -> some View {
        #if os(watchOS)
        List {
            if videoPages.count <= 1 {
                NavigationLink(destination: { VideoDownloadView(bvid: videoDetails["BV"]!, videoDetails: videoDetails) }, label: {
                    Label("Video.download", systemImage: "arrow.down.doc")
                })
            } else {
                Button(action: {
                    videoPartShouldShowDownloadTip = true
                    mainVerticalTabViewSelection = 3
                    // 「更多」是 NavigationLink 推进来的独立页面；只切底层 TabView 不返回的话，
                    // 用户还停在菜单里，必须再点一次返回才看见分 P 下载页
                    dismissAction?()
                }, label: {
                    Label("Video.download", systemImage: "arrow.down.doc")
                })
            }
            Button(action: {
                let headers: HTTPHeaders = [
                    "cookie": "SESSDATA=\(sessdata); buvid3=\(globalBuvid3); buvid4=\(globalBuvid4)",
                    "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
                ]
                AF.request("https://api.bilibili.com/x/v2/history/toview/add", method: .post, parameters: ["bvid": videoDetails["BV"]!, "csrf": biliJct], headers: headers).response { response in
                    do {
                        let json = try JSON(data: response.data ?? Data())
                        if let code = json["code"].int {
                            if code == 0 {
                                tipWithText(String(localized: "Video.added"), symbol: "checkmark.circle.fill")
                            } else {
                                tipWithText(json["message"].string ?? String(localized: "Video.unkonwn-error"), symbol: "xmark.circle.fill")
                            }
                        } else {
                            tipWithText(String(localized: "Video.unkonwn-error"), symbol: "xmark.circle.fill")
                        }
                    } catch {
                        tipWithText(String(localized: "Video.unkonwn-error"), symbol: "xmark.circle.fill")
                    }
                }
            }, label: {
                Label("Video.watch-later", systemImage: "memories.badge.plus")
            })
            ShareLink(item: URL(string: "https://bilibili.com/video/\(videoDetails["BV"]!)")!) {
                Label("分享", systemImage: "square.and.arrow.up")
            }
            NavigationLink(destination: {
                VStack {
                    if let qrImg = continueQr {
                        Image(uiImage: UIImage(cgImage: qrImg))
                            .resizable()
                            .frame(width: 130, height: 130)
                        Text("使用“相机”App")
                            .bold()
                    }
                }
                .onAppear {
                    var tmpStr = ""
                    for (key, value) in videoDetails {
                        tmpStr += "\(key)=\(value)&"
                    }
                    tmpStr.removeLast()
                    continueQr = EFQRCode.generate(for: "drkbili://withvideodetail/\(tmpStr)")
                }
            }, label: {
                Label("在iPhone上继续", systemImage: "iphone.and.arrow.forward")
            })
        }
        #else
        NavigationStack {
            List {
                Section {
                    Button(action: {
                        isDownloadPresented = true
                    }, label: {
                        Label("Video.download", systemImage: "arrow.down.doc")
                    })
                    .sheet(isPresented: $isDownloadPresented, content: { VideoDownloadView(bvid: videoDetails["BV"]!, videoDetails: videoDetails) })
                }
                Section {
                    Button(action: {
                        let headers: HTTPHeaders = [
                            "cookie": "SESSDATA=\(sessdata); buvid3=\(globalBuvid3); buvid4=\(globalBuvid4)",
                            "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
                        ]
                        AF.request("https://api.bilibili.com/x/v2/history/toview/add", method: .post, parameters: ["bvid": videoDetails["BV"]!, "csrf": biliJct], headers: headers).response { response in
                            do {
                                let json = try JSON(data: response.data ?? Data())
                                if let code = json["code"].int {
                                    if code == 0 {
                                        tipWithText(String(localized: "Video.added"), symbol: "checkmark.circle.fill")
                                    } else {
                                        tipWithText(json["message"].string ?? String(localized: "Video.unkonwn-error"), symbol: "xmark.circle.fill")
                                    }
                                } else {
                                    tipWithText(String(localized: "Video.unkonwn-error"), symbol: "xmark.circle.fill")
                                }
                            } catch {
                                tipWithText(String(localized: "Video.unkonwn-error"), symbol: "xmark.circle.fill")
                            }
                            isMoreMenuPresented = false
                        }
                    }, label: {
                        Label("Video.watch-later", systemImage: "memories.badge.plus")
                    })
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: {
                        isMoreMenuPresented = false
                    }, label: {
                        Text("完成")
                    })
                }
            }
        }
        .presentationDetents([.medium, .large])
        #endif
    }
    #if os(watchOS)
    @ViewBuilder var watchDetailFirstPage: some View {
        VStack {
            Spacer()
            WebImage(url: URL(string: videoDetails["Pic"]! + "@240w_160h")!, options: [.progressiveLoad, .scaleDownLargeImages])
                .placeholder {
                    RoundedRectangle(cornerRadius: 14)
                        .frame(width: 120, height: 80)
                        .foregroundColor(Color(hex: 0x3D3D3D))
                        .redacted(reason: .placeholder)
                }
                .resizable()
                .cornerRadius(10)
                .scaledToFit()
                .frame(width: 120, height: 80)
                .shadow(color: .black.opacity(0.5), radius: 5, x: 1, y: 2)
                .offset(y: 8)
                .sheet(isPresented: $isCoverImageViewPresented, content: { ImageViewerView(url: videoDetails["Pic"]!) })
                .onTapGesture {
                    if !swipeGuard.isSwiping {
                        isCoverImageViewPresented = true
                    }
                }
            Spacer()
                .frame(height: 20)
            MarqueeText(text: videoDetails["Title"]!, font: .systemFont(ofSize: 12, weight: .bold), leftFade: 15, rightFade: 15, startDelay: 1.5, alignment: .center)
                .padding(.horizontal, 10)
            Text(videoDetails["UP"]!)
                .lineLimit(1)
                .font(.system(size: 12))
                .padding(.horizontal, 40)
                .padding(.vertical, 0)
                .opacity(0.65)
        }
    }
    @ViewBuilder var watchDetailSecondPage: some View {
        ScrollView {
            VStack {
                if owner["ID"] != nil {
                    Button(action: {
                        if !swipeGuard.isSwiping {
                            isWatchAuthorDetailPresented = true
                        }
                    }, label: {
                        HStack {
                            WebImage(url: URL(string: owner["Face"]! + "@100w"))
                                .resizable()
                                .placeholder {
                                    Circle()
                                        .redacted(reason: .placeholder)
                                }
                                .frame(width: 40, height: 40)
                                .clipShape(Circle())
                            VStack {
                                HStack {
                                    Text(owner["Name"]!)
                                        .font(.system(size: 16, weight: .bold))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.1)
                                    Spacer()
                                }
                                HStack {
                                    Text("\(String(ownerFansCount).shorter())粉丝")
                                        .font(.system(size: 11))
                                        .lineLimit(1)
                                        .opacity(0.6)
                                    Spacer()
                                }
                            }
                            Spacer()
                        }
                    })
                    .wrapIf({ if #available(watchOS 26.0, *) { true } else { false } }()) { content in
                        if #available(watchOS 26.0, *) {
                            content
                                .buttonStyle(.glass)
                        }
                    }
                    .buttonBorderShape(.roundedRectangle(radius: 18))
                    .accessibilityIdentifier("AuthorDetailButton")
                    .navigationDestination(isPresented: $isWatchAuthorDetailPresented) {
                        if let ownerID = owner["ID"] {
                            UserDetailView(uid: ownerID)
                        }
                    }
                }
                LazyVStack {
                    HStack {
                        // 长按点赞约 1.5 秒触发三连（点赞+投币+收藏）；进度条沿液态玻璃方块边缘从顶部中间绕一圈
                        WatchTripleLikeButton(isLiked: isLiked, likeCount: stat["Like"]?.shorter() ?? "", state: triplePressState) {
                            guard !swipeGuard.isSwiping else { return }
                            guard !triplePressState.triggered, !isTripleActionRunning else { return }
                            let headers: HTTPHeaders = [
                                "cookie": "SESSDATA=\(sessdata); bili_jct=\(biliJct); DedeUserID=\(dedeUserID); DedeUserID__ckMd5=\(dedeUserID__ckMd5); buvid3=\(globalBuvid3); buvid4=\(globalBuvid4)",
                                "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
                            ]
                            AF.request("https://api.bilibili.com/x/web-interface/archive/like", method: .post, parameters: ["bvid": videoDetails["BV"]!, "like": isLiked ? 2 : 1, "eab_x": 2, "ramval": 0, "source": "web_normal", "ga": 1, "csrf": biliJct], encoding: URLEncoding.httpBody, headers: headers).response { response in
                                DispatchQueue.main.async {
                                    guard let data = response.data, let json = try? JSON(data: data), json["code"].int == 0 else {
                                        if let data = response.data, let json = try? JSON(data: data) {
                                            _ = CheckBApiError(from: json)
                                        } else {
                                            tipWithText("操作失败", symbol: "xmark.circle.fill")
                                        }
                                        return
                                    }
                                    if isLiked {
                                        tipWithText(String(localized: "Video.action.canceled"), symbol: "checkmark.circle.fill")
                                    } else {
                                        tipWithText(String(localized: "Video.action.liked"), symbol: "checkmark.circle.fill")
                                    }
                                    adjustStat("Like", by: isLiked ? -1 : 1)
                                    isLiked.toggle()
                                }
                            }
                        } onTriple: {
                            performTripleAction()
                        }
                        .buttonBorderShape(.roundedRectangle(radius: 18))
                        Button(action: {
                            guard !swipeGuard.isSwiping else { return }
                            if !isCoined {
                                isCoinViewPresented = true
                            }
                        }, label: {
                            VStack {
                                Image(systemName: isCoined ? "b.circle.fill" : "b.circle")
                                    .foregroundColor(isCoined ? Color(hex: 0xfa678e)  : .white)
                                    .bold()
                                Text(stat["Coin"]?.shorter() ?? "")
                                    .font(.system(size: 11))
                                    .foregroundColor(isCoined ? Color(hex: 0xfa678e)  : .white)
                                    .opacity(isCoined ? 1 : 0.6)
                                    .minimumScaleFactor(0.1)
                                    .scaledToFit()
                            }
                        })
                        .buttonBorderShape(.roundedRectangle(radius: 18))
                        .overlay { TripleProgressBorder(state: triplePressState) }
                        .sheet(isPresented: $isCoinViewPresented, content: { VideoThrowCoinView(bvid: videoDetails["BV"]!, isCoined: $isCoined, stat: $stat) })
                        Button(action: {
                            guard !swipeGuard.isSwiping else { return }
                            isFavoriteChoosePresented = true
                        }, label: {
                            VStack {
                                Image(systemName: isFavoured ? "star.fill" : "star")
                                    .foregroundColor(isFavoured ? Color(hex: 0xf9678f) : .white)
                                Text(stat["Favorite"]?.shorter() ?? "")
                                    .font(.system(size: 11))
                                    .foregroundColor(isFavoured ? Color(hex: 0xfa678e)  : .white)
                                    .opacity(isFavoured ? 1 : 0.6)
                                    .minimumScaleFactor(0.1)
                                    .scaledToFit()
                            }
                        })
                        .buttonBorderShape(.roundedRectangle(radius: 18))
                        .overlay { TripleProgressBorder(state: triplePressState) }
                    }
                    .wrapIf({ if #available(watchOS 26.0, *) { true } else { false } }()) { content in
                        if #available(watchOS 26.0, *) {
                            content
                                .buttonStyle(.glass)
                        }
                    }
                    .buttonBorderShape(.roundedRectangle(radius: 18))
                    .sheet(isPresented: $isFavoriteChoosePresented, content: { VideoFavoriteAddView(videoDetails: $videoDetails, isFavoured: $isFavoured, stat: $stat) })
                    Spacer()
                        .frame(height: 10)
                    VStack {
                        HStack {
                            Image(systemName: "text.word.spacing")
                            Text("\(videoDetails["Danmaku"]!.shorter()) 弹幕")
                            Spacer()
                        }
                        HStack {
                            Image(systemName: "person.2")
                            Text("\(nowPlayingCount) 人在看")
                                .offset(x: -1)
                            Spacer()
                        }
                        .offset(x: -2)
                        HStack {
                            Image(systemName: "play.circle")
                            Text("\(videoDetails["View"]!.shorter()) 播放")
                                .offset(x: 1)
                            Spacer()
                        }
                        HStack {
                            Image(systemName: "clock")
                            Text("发布于 \(publishTime)")
                            Spacer()
                        }
                        HStack {
                            Image(systemName: "movieclapper")
                            Text(videoDetails["BV"]!)
                            Spacer()
                        }
                        .offset(x: -1)
                    }
                    .font(.system(size: 11))
                    .opacity(0.6)
                    .padding(.horizontal, 10)
                    Spacer()
                        .frame(height: 5)
                    HStack {
                        VStack {
                            Image(systemName: "info.circle")
                            Spacer()
                        }
                        Text(videoDesc)
                        Spacer()
                    }
                    .font(.system(size: 12))
                    .opacity(0.65)
                    .padding(.horizontal, 8)
                    HStack {
                        VStack {
                            Image(systemName: "tag")
                            Spacer()
                        }
                        Text(tagText)
                        Spacer()
                    }
                    .font(.system(size: 12))
                    .opacity(0.65)
                    .padding(.horizontal, 8)
                    .onAppear {
                        tagDisplayedNum = 0
                        tagText = ""
                        for text in tags {
                            tagDisplayedNum += 1
                            if tagDisplayedNum == tags.count {
                                tagText += text
                            } else {
                                tagText += text + " / "
                            }
                        }
                    }
                }
            }
        }
    }
    #endif
    
    /// 点赞/投币/收藏成功后同步本地统计数，退出重进前也能立刻看到数量变化
    func adjustStat(_ key: String, by delta: Int) {
        guard let current = Int64(stat[key] ?? ""), current >= 0 else { return }
        stat[key] = String(Swift.max(0, current + Int64(delta)))
    }

    /// 长按点赞触发一键三连：缺哪个补哪个（已点赞则跳点赞、已投币跳投币、已收藏跳收藏），
    /// 顺序为点赞 → 投币（2 枚）→ 收藏到第一个收藏夹
    func performTripleAction() {
        guard !isTripleActionRunning else { return }
        guard let bvid = videoDetails["BV"], !bvid.isEmpty else { return }
        isTripleActionRunning = true
        let headers: HTTPHeaders = [
            "cookie": "SESSDATA=\(sessdata); bili_jct=\(biliJct); DedeUserID=\(dedeUserID); DedeUserID__ckMd5=\(dedeUserID__ckMd5); buvid3=\(globalBuvid3); buvid4=\(globalBuvid4)",
            "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
        ]
        let favHeaders: HTTPHeaders = [
            "cookie": "SESSDATA=\(sessdata); bili_jct=\(biliJct); DedeUserID=\(dedeUserID); DedeUserID__ckMd5=\(dedeUserID__ckMd5); buvid3=\(globalBuvid3); buvid4=\(globalBuvid4)",
            "referer": "https://www.bilibili.com/video/\(bvid)/",
            "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
        ]

        func finishTriple(_ success: Bool) {
            DispatchQueue.main.async {
                if success {
                    tipWithText("已三连", symbol: "checkmark.circle.fill")
                }
                isTripleActionRunning = false
            }
        }

        func doFavorite() {
            if isFavoured {
                finishTriple(true)
                return
            }
            let avid = bv2av(bvid: bvid)
            requestJSON("https://api.bilibili.com/x/v3/fav/folder/created/list-all?type=2&rid=\(avid)&up_mid=\(dedeUserID)", headers: favHeaders) { respJson, isSuccess in
                guard isSuccess, CheckBApiError(from: respJson) else {
                    finishTriple(true)
                    return
                }
                guard let firstFolder = respJson["data"]["list"].array?.first,
                      let folderId = firstFolder["id"].int64 else {
                    finishTriple(true)
                    return
                }
                AF.request("https://api.bilibili.com/x/v3/fav/resource/deal", method: .post, parameters: ["rid": avid, "type": 2, "add_media_ids": folderId, "csrf": biliJct], encoding: URLEncoding.httpBody, headers: favHeaders).response { response in
                    DispatchQueue.main.async {
                        if let data = response.data, let json = try? JSON(data: data), json["code"].int == 0 {
                            if !isFavoured {
                                isFavoured = true
                                adjustStat("Favorite", by: 1)
                            }
                            tipWithText("已三连", symbol: "checkmark.circle.fill")
                        } else if let data = response.data, let json = try? JSON(data: data) {
                            _ = CheckBApiError(from: json)
                        }
                        isTripleActionRunning = false
                    }
                }
            }
        }

        func doCoin() {
            if isCoined {
                doFavorite()
                return
            }
            AF.request("https://api.bilibili.com/x/web-interface/coin/add", method: .post, parameters: ["bvid": bvid, "multiply": 2, "select_like": 0, "csrf": biliJct], encoding: URLEncoding.httpBody, headers: headers).response { response in
                DispatchQueue.main.async {
                    if let data = response.data, let json = try? JSON(data: data), json["code"].int == 0 {
                        isCoined = true
                        adjustStat("Coin", by: 2)
                    } else if let data = response.data, let json = try? JSON(data: data) {
                        _ = CheckBApiError(from: json)
                    }
                    doFavorite()
                }
            }
        }

        if isLiked {
            doCoin()
            return
        }
        AF.request("https://api.bilibili.com/x/web-interface/archive/like", method: .post, parameters: ["bvid": bvid, "like": 1, "eab_x": 2, "ramval": 0, "source": "web_normal", "ga": 1, "csrf": biliJct], encoding: URLEncoding.httpBody, headers: headers).response { response in
            DispatchQueue.main.async {
                if let data = response.data, let json = try? JSON(data: data), json["code"].int == 0 {
                    isLiked = true
                    adjustStat("Like", by: 1)
                } else if let data = response.data, let json = try? JSON(data: data) {
                    _ = CheckBApiError(from: json)
                }
                doCoin()
            }
        }
    }

    @inline(__always)
    func decodeVideo(isAudio: Bool = false) {
        decodeVideoCore(isAudio: isAudio, isRetry: false)
    }

    /// 起播/重解析用的码率档：长视频（≥15 分钟）自动从低一档起，不等卡住
    var playQN: Int { forcedPlayQN ?? VideoPlayQuality.qn(step: playResolveStep, duration: resolvedVideoDuration) }

    /// 已经知道的分P CID：进详情页时 view 接口带回过 pages，就不用再问一次
    var knownVideoCID: Int64? {
        guard let cid = videoPages.first?["CID"], let value = Int64(cid), value > 0 else { return nil }
        return value
    }

    /// 官方源取播放地址。抽出来是为了让「CID 已知」时能跳过 view 那一次往返：
    /// 手表上每次 API 往返 0.5~1.5 秒，短视频的起播时间大半耗在这种串行等待上
    @inline(__always)
    func fetchOfficialPlayURL(cid: Int64, isAudio: Bool, isRetry: Bool, headers: HTTPHeaders, usesHTML5: Bool = false) {
        let requestURL = officialPlayURLRequestString(bvid: videoDetails["BV"]!, cid: cid, qn: playQN, usesHTML5: usesHTML5)
        requestJSON(requestURL, headers: headers) { respJson, isSuccess in
            if isSuccess {
                if !CheckBApiError(from: respJson) {
                    handleDecodeFailure(isAudio: isAudio, isRetry: isRetry, message: nil)
                    return
                }
                guard let playUrl = officialPlayURLFromResponse(respJson) else {
                    handleDecodeFailure(isAudio: isAudio, isRetry: isRetry, message: "视频地址获取失败（durl缺失）")
                    return
                }
                videoLink = playUrl
                videoCID = cid
                videoBvid = videoDetails["BV"]!
                playResolveToken += 1
                #if !os(watchOS)
                isDecoded = true
                #else
                if !isAudio {
                    isVideoPlayerPresented = true
                } else {
                    playAudio(url: videoLink, id: videoDetails["BV"]!)
                }
                isLoading = false
                #endif
            } else {
                handleDecodeFailure(isAudio: isAudio, isRetry: isRetry, message: "网络请求失败，可能被B站风控拦截")
            }
        }
    }

    /// 时长来源：view 接口的 data.duration；列表带过来的 "12:34"、"1:02:03" 文本也能解析
    var resolvedVideoDuration: Double {
        if videoDurationSeconds > 0 { return videoDurationSeconds }
        let text = videoDetails["Duration"] ?? ""
        guard !text.isEmpty else { return 0 }
        var seconds: Double = 0
        for part in text.split(separator: ":") {
            let value = Double(part.trimmingCharacters(in: .whitespaces)) ?? 0
            seconds = seconds * 60 + value
        }
        return seconds
    }

    #if os(watchOS)
    /// 预解析：详情页信息一回来就悄悄取一份播放地址，点播放时直接起播
    @inline(__always)
    func prefetchPlayLink(cid: Int64) {
        guard VideoParseSource.resolve(videoGetterSource) == .official, cid > 0 else { return }
        if isPrefetchingPlayLink { return }
        if !prefetchedPlayLink.isEmpty, Date().timeIntervalSince(prefetchedPlayAt) < 180, prefetchedPlayCID == cid { return }
        isPrefetchingPlayLink = true
        let headers: HTTPHeaders = [
            "cookie": "SESSDATA=\(sessdata); buvid3=\(globalBuvid3); buvid4=\(globalBuvid4)",
            "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
        ]
        requestJSON("https://api.bilibili.com/x/player/playurl?bvid=\(videoDetails["BV"]!)&cid=\(cid)&qn=\(playQN)", headers: headers) { respJson, isSuccess in
            isPrefetchingPlayLink = false
            guard isSuccess, CheckBApiError(from: respJson), let playUrl = respJson["data"]["durl"][0]["url"].string else { return }
            prefetchedPlayLink = playUrl.replacingOccurrences(of: "\\u0026", with: "&")
            prefetchedPlayCID = cid
            prefetchedPlayAt = Date()
            // 顺手用 Range 请求把 CDN 的 DNS/TLS 和边缘缓存预热掉：
            // 手表上这一步往往就吃掉 1~3 秒，预热过点播放就能直接发首包。
            // 原来只预热 64KB，720P 连 moov + 首个 GOP 都不够，AVPlayer 还得自己再等一轮；
            // 预热只要够 moov + 首个 GOP：原来是 768KB，手表上这一大坨会和播放器自己的首包
            // 抢同一条连接/带宽（尤其蜂窝），点播放反而更慢。改成 192KB，够用又不抢
            var warmHeaders = headers
            warmHeaders["Range"] = "bytes=0-196607"
            AF.request(prefetchedPlayLink, headers: warmHeaders).response { _ in }
        }
    }

    @inline(__always)
    func hasFreshPrefetchedPlayLink() -> Bool {
        !prefetchedPlayLink.isEmpty
            && Date().timeIntervalSince(prefetchedPlayAt) < 180
            && (videoCID == 0 || videoCID == prefetchedPlayCID)
    }

    @inline(__always)
    /// 起播成功、稳住几秒后回切默认画质：只试一次，回切后又挂就老实待在低档
    func restorePreferredQuality() {
        guard !hasTriedRestoreQuality else { return }
        hasTriedRestoreQuality = true
        let target = VideoPlayQuality.restoreQN
        // 已经是目标档或更高就不用再重解析一次，白白卡一下
        guard playQN < target else { return }
        // 长视频（≥15 分钟）按设计就用 480P 起播，这不是「失败降档」：
        // 这种再回切 720P 等于重新解析 + 换一台播放器，画面必定黑一段再续播 ——
        // 用户看到的就是「都出画了，过一会儿又变黑」。只有真因为失败降过档才回切
        guard !(playResolveStep == 0 && resolvedVideoDuration >= 15 * 60) else { return }
        invalidatePrefetchedPlayLink()
        // invalidate 会把档位再退一格，这里复位成默认档，并把目标档位钉死，
        // 否则长视频按 duration 又会算回 480P，等于白切
        playResolveStep = 0
        forcedPlayQN = target
        decodeVideo()
    }

    func invalidatePrefetchedPlayLink() {
        prefetchedPlayLink = ""
        prefetchedPlayAt = Date.distantPast
        // 回切钉住的档位只在这一次重解析里有效，之后按正常阶梯降档
        forcedPlayQN = nil
        // 每次重新解析都往下退一档：同码率大概率拿到一模一样的地址
        playResolveStep = Swift.min(playResolveStep + 1, 2)
    }
    #endif

    @inline(__always)
    func handleDecodeFailure(isAudio: Bool, isRetry: Bool, message: String?) {
        if !isRetry {
            // 同一个地址反复重解析没意义：先降一档码率，换一条地址再试
            forcedPlayQN = nil
            playResolveStep = Swift.min(playResolveStep + 1, 2)
            // 失败后刷新 buvid3/buvid4 再重试一次
            requestJSON("https://api.bilibili.com/x/frontend/finger/spi") { respJson, isSuccess in
                if isSuccess {
                    if let b3 = respJson["data"]["b_3"].string { globalBuvid3 = b3 }
                    if let b4 = respJson["data"]["b_4"].string { globalBuvid4 = b4 }
                }
                decodeVideoCore(isAudio: isAudio, isRetry: true)
            }
        } else {
            if let message {
                tipWithText(message, symbol: "xmark.circle.fill")
            }
            #if os(watchOS)
            isLoading = false
            #endif
        }
    }

    @inline(__always)
    func decodeVideoCore(isAudio: Bool, isRetry: Bool) {
        let source = VideoParseSource.resolve(videoGetterSource)
        #if os(watchOS)
        // 预解析命中就跳过 view + playurl 两次往返，点了就播
        if !isAudio, source == .official, hasFreshPrefetchedPlayLink() {
            videoLink = prefetchedPlayLink
            videoCID = prefetchedPlayCID
            videoBvid = videoDetails["BV"]!
            playResolveToken += 1
            isVideoPlayerPresented = true
            isLoading = false
            return
        }
        #endif
        let headers: HTTPHeaders = [
            "cookie": "SESSDATA=\(sessdata); buvid3=\(globalBuvid3); buvid4=\(globalBuvid4)",
            "User-Agent": videoParseUserAgent
        ]
        if isAudio || source.isOfficial {
            let usesHTML5 = !isAudio && source == .officialHTML5
            if !isAudio, let knownCID = knownVideoCID {
                fetchOfficialPlayURL(cid: knownCID, isAudio: isAudio, isRetry: isRetry, headers: headers, usesHTML5: usesHTML5)
                return
            }
            requestJSON("https://api.bilibili.com/x/web-interface/view?bvid=\(videoDetails["BV"]!)", headers: headers) { respJson, isSuccess in
                if isSuccess {
                    if !CheckBApiError(from: respJson) {
                        handleDecodeFailure(isAudio: isAudio, isRetry: isRetry, message: nil)
                        return
                    }
                    let cid = respJson["data"]["pages"][0]["cid"].int64 ?? respJson["data"]["cid"].int64 ?? 0
                    if cid == 0 {
                        handleDecodeFailure(isAudio: isAudio, isRetry: isRetry, message: "视频信息异常：无法获取分P信息")
                        return
                    }
                    fetchOfficialPlayURL(cid: cid, isAudio: isAudio, isRetry: isRetry, headers: headers, usesHTML5: usesHTML5)
                } else {
                    handleDecodeFailure(isAudio: isAudio, isRetry: isRetry, message: "网络请求失败，可能被B站风控拦截")
                }
            }
        } else if source.isThirdParty {
            let bvid = videoDetails["BV"]!
            requestParsedVideoPlayURL(source: source, bvid: bvid, pageIndex: 0, headers: makeVideoParseRequestHeaders()) { playURL, errorMessage in
                if let playURL {
                    videoLink = playURL
                    videoBvid = bvid
                    videoCID = knownVideoCID ?? 0
                    playResolveToken += 1
                    #if !os(watchOS)
                    isDecoded = true
                    #else
                    isVideoPlayerPresented = true
                    isLoading = false
                    #endif
                } else {
                    handleDecodeFailure(isAudio: isAudio, isRetry: isRetry, message: errorMessage ?? "\(source.displayName)解析失败")
                }
            }
        }
    }

    struct VideoFavoriteAddView: View {
        @Binding var videoDetails: [String: String]
        @Binding var isFavoured: Bool
        @Binding var stat: [String: String]
        @Environment(\.dismiss) private var dismiss
        @AppStorage("DedeUserID") private var dedeUserID = ""
        @AppStorage("DedeUserID__ckMd5") private var dedeUserID__ckMd5 = ""
        @AppStorage("SESSDATA") private var sessdata = ""
        @AppStorage("bili_jct") private var biliJct = ""
        @State private var favoriteFolderList = [[String: String]]()
        @State private var isFavoriteTargetIn = [Bool]()
        @State private var isItemLoading = [Bool]()
        var body: some View {
            NavigationStack {
                List {
                    if isItemLoading.count != 0 {
                        ForEach(0..<favoriteFolderList.count, id: \.self) { i in
                            Button(action: {
                                isItemLoading[i] = true
                                let headers: HTTPHeaders = [
                                    "cookie": "SESSDATA=\(sessdata);",
                                    "referer": "https://www.bilibili.com/video/\(videoDetails["BV"]!)/",
                                    "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
                                ]
                                let avid = bv2av(bvid: videoDetails["BV"]!)
                                AF.request("https://api.bilibili.com/x/v3/fav/resource/deal", method: .post, parameters: ["rid": avid, "type": 2, "\(isFavoriteTargetIn[i] ? "del" : "add")_media_ids": Int64(favoriteFolderList[i]["ID"]!)!, "csrf": biliJct], headers: headers).response { response in
                                    if let rpd = response.data {
                                        if !CheckBApiError(from: try! JSON(data: rpd)) {
                                            isItemLoading[i] = false
                                            return
                                        }
                                        let wasFavoured = isFavoured
                                        isFavoriteTargetIn[i].toggle()
                                        let nowFavoured = isFavoriteTargetIn.contains(true)
                                        if wasFavoured != nowFavoured,
                                           let current = Int64(stat["Favorite"] ?? ""), current >= 0 {
                                            stat["Favorite"] = String(Swift.max(0, current + (nowFavoured ? 1 : -1)))
                                        }
                                        isFavoured = nowFavoured
                                    }
                                    isItemLoading[i] = false
                                }
                            }, label: {
                                HStack {
                                    if !isItemLoading[i] {
                                        if isFavoriteTargetIn[i] {
                                            Image(systemName: "checkmark")
                                                .foregroundColor(Color.blue)
                                        }
                                        Text(favoriteFolderList[i]["Title"]!)
                                    } else {
                                        Spacer()
                                        ProgressView()
                                        Spacer()
                                    }
                                }
                            })
                        }
                    } else {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                    }
                }
                .navigationTitle(String(localized: "Video.add-to-favorites"))
                .navigationBarTitleDisplayMode(.inline)
            }
            .presentationDetents([.medium, .large])
            .onAppear {
                let headers: HTTPHeaders = [
                    "cookie": "SESSDATA=\(sessdata);",
                    "User-Agent": "Mozilla/5.0"
                ]
                let avid = bv2av(bvid: videoDetails["BV"]!)
                requestJSON("https://api.bilibili.com/x/v3/fav/folder/created/list-all?type=2&rid=\(avid)&up_mid=\(dedeUserID)", headers: headers) { respJson, isSuccess in
                    if isSuccess {
                        if !CheckBApiError(from: respJson) { return }
                        for folder in respJson["data"]["list"] {
                            favoriteFolderList.append(["ID": String(folder.1["id"].int64 ?? 0), "Title": folder.1["title"].string ?? "", "Count": String(folder.1["media_count"].int ?? 0)])
                            isFavoriteTargetIn.append((folder.1["fav_state"].int ?? 0) == 0 ? false : true)
                            isItemLoading.append(false)
                        }
                    }
                }
            }
        }
    }
    
    #if os(watchOS)
    struct DetailViewVideoPartPageBase: View {
        @Binding var videoDetails: [String: String]
        @Binding var videoPages: [[String: String]]
        @Binding var isLoading: Bool
        @Binding var videoPartShouldShowDownloadTip: Bool
        @Binding var isPartPageActive: Bool
        @AppStorage("DedeUserID") private var dedeUserID = ""
        @AppStorage("DedeUserID__ckMd5") private var dedeUserID__ckMd5 = ""
        @AppStorage("SESSDATA") private var sessdata = ""
        @AppStorage("bili_jct") private var biliJct = ""
        @AppStorage("VideoGetterSource") private var videoGetterSource = "official"
        @State private var isVideoPlayerPresented = false
        @State private var downloadTipOffset: CGFloat = 0.0
        @State private var downloadTipOpacity: CGFloat = 1.0
        @State private var isDownloadPresented = false
        @State private var videoLink = ""
        @State private var videoBvid = ""
        @State private var videoCID: Int64 = 0
        var body: some View {
            List {
                if videoPages.count != 0 {
                    ForEach(0..<videoPages.count, id: \.self) { i in
                        Button(action: {
                            isLoading = true
                            decodeVideo(forPageIndex: i)
                        }, label: {
                            ZStack {
                                HStack {
                                    Text(String(i + 1))
                                    Text(videoPages[i]["Title"]!)
                                    Spacer()
                                }
                                if videoPartShouldShowDownloadTip && i == 0 {
                                    HStack {
                                        Spacer()
                                        Image(systemName: "hand.point.up.left")
                                            .font(.system(size: 30))
                                            .offset(x: downloadTipOffset, y: 10)
                                            .opacity(downloadTipOpacity)
                                            .animation(.easeOut(duration: 2.0), value: downloadTipOffset)
                                            .animation(.easeIn(duration: 1.0), value: downloadTipOpacity)
                                            .onAppear {
                                                DispatchQueue(label: "com.darock.DarockBili.PartVideoDownloadTip", qos: .userInteractive).async {
                                                    downloadTipOffset = -40
                                                    sleep(3)
                                                    downloadTipOpacity = 0
                                                    sleep(1)
                                                    videoPartShouldShowDownloadTip = false
                                                }
                                            }
                                    }
                                }
                            }
                        })
                        .swipeActions {
                            Button(action: {
                                let headers: HTTPHeaders = [
                                    "cookie": "SESSDATA=\(sessdata); buvid3=\(globalBuvid3); buvid4=\(globalBuvid4)",
                                    "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
                                ]
                                requestJSON("https://api.bilibili.com/x/web-interface/view?bvid=\(videoDetails["BV"]!)", headers: headers) { respJson, isSuccess in
                                    if isSuccess {
                                        if !CheckBApiError(from: respJson) { return }
                                        let cid = respJson["data"]["pages"][i]["cid"].int64!
                                        videoCID = cid
                                        requestJSON("https://api.bilibili.com/x/player/playurl?platform=html5&bvid=\(videoDetails["BV"]!)&cid=\(cid)&qn=\(VideoPlayQuality.preferredQN)", headers: headers) { respJson, isSuccess in
                                            if isSuccess {
                                                if !CheckBApiError(from: respJson) { return }
                                                VideoDownloadView.downloadLink = respJson["data"]["durl"][0]["url"].string!.replacingOccurrences(of: "\\u0026", with: "&")
                                                VideoDownloadView.downloadCID = cid
                                                isDownloadPresented = true
                                            }
                                        }
                                    }
                                }
                            }, label: {
                                Image(systemName: "arrow.down.doc")
                            })
                        }
                    }
                }
            }
            .background {
                GeometryReader { proxy in
                    let frame = proxy.frame(in: .named("KariWatchDetailVerticalPages"))
                    Color.clear
                        .onAppear {
                            updatePartPageActive(frame)
                        }
                        .onChange(of: frame) { _, newFrame in
                            updatePartPageActive(newFrame)
                        }
                }
            }
            .onDisappear {
                isPartPageActive = false
            }
            .sheet(isPresented: $isDownloadPresented, content: { VideoDownloadView(bvid: videoDetails["BV"]!, videoDetails: videoDetails, isPaged: true) })
            .sheet(isPresented: $isVideoPlayerPresented, content: {
                VideoPlayerView(videoDetails: $videoDetails, videoLink: $videoLink, videoBvid: $videoBvid, videoCID: $videoCID, onRelink: { decodeVideo() })
                    .toolbar(.hidden)
            })
        }

        /// 按页面在竖向分页坐标空间里的位置判断它是不是当前显示的那一页
        private func updatePartPageActive(_ frame: CGRect) {
            guard frame.height > 1 else { return }
            let active = abs(frame.minY) < frame.height * 0.5
            if isPartPageActive != active {
                isPartPageActive = active
            }
        }
        
        @inline(__always)
        func decodeVideo(forPageIndex pageIndex: Int? = nil) {
            let page = max(0, pageIndex ?? 0)
            let source = VideoParseSource.resolve(videoGetterSource)
            let headers: HTTPHeaders = [
                "cookie": "SESSDATA=\(sessdata); buvid3=\(globalBuvid3); buvid4=\(globalBuvid4)",
                "User-Agent": videoParseUserAgent
            ]
            if source.isOfficial {
                let usesHTML5 = source == .officialHTML5
                if page < videoPages.count, let cid = Int64(videoPages[page]["CID"] ?? "") {
                    requestOfficialPartPlayURL(cid: cid, usesHTML5: usesHTML5, headers: headers)
                    return
                }
                requestJSON("https://api.bilibili.com/x/web-interface/view?bvid=\(videoDetails["BV"]!)", headers: headers) { respJson, isSuccess in
                    if isSuccess {
                        if !CheckBApiError(from: respJson) {
                            fetchPartDecodeFailed("视频信息获取失败")
                            return
                        }
                        let pages = respJson["data"]["pages"].array ?? []
                        let cid = page < pages.count ? (pages[page]["cid"].int64 ?? 0) : (respJson["data"]["cid"].int64 ?? 0)
                        if cid == 0 {
                            fetchPartDecodeFailed("视频信息异常：无法获取分P信息")
                            return
                        }
                        requestOfficialPartPlayURL(cid: cid, usesHTML5: usesHTML5, headers: headers)
                    } else {
                        fetchPartDecodeFailed("网络请求失败，可能被B站风控拦截")
                    }
                }
            } else if source.isThirdParty {
                requestParsedVideoPlayURL(source: source, bvid: videoDetails["BV"]!, pageIndex: page, headers: makeVideoParseRequestHeaders()) { playUrl, errorMessage in
                    if let playUrl {
                        videoLink = playUrl
                        videoBvid = videoDetails["BV"]!
                        // 分P信息缺失时不要留下上一条视频的 CID，清成 0 交给播放器按 bvid 补查
                        videoCID = (page < videoPages.count ? Int64(videoPages[page]["CID"] ?? "") : nil) ?? 0
                        isVideoPlayerPresented = true
                        isLoading = false
                    } else {
                        tipWithText(errorMessage ?? "\(source.displayName)解析失败", symbol: "xmark.circle.fill")
                        isLoading = false
                    }
                }
            }
        }

        private func requestOfficialPartPlayURL(cid: Int64, usesHTML5: Bool, headers: HTTPHeaders) {
            let bvid = videoDetails["BV"]!
            let requestURL = officialPlayURLRequestString(bvid: bvid, cid: cid, qn: VideoPlayQuality.preferredQN, usesHTML5: usesHTML5)
            requestJSON(requestURL, headers: headers) { respJson, isSuccess in
                if isSuccess {
                    if !CheckBApiError(from: respJson) {
                        fetchPartDecodeFailed("视频地址获取失败")
                        return
                    }
                    guard let playUrl = officialPlayURLFromResponse(respJson) else {
                        fetchPartDecodeFailed("视频地址获取失败（durl缺失）")
                        return
                    }
                    videoLink = playUrl
                    videoCID = cid
                    videoBvid = bvid
                    isVideoPlayerPresented = true
                    isLoading = false
                } else {
                    fetchPartDecodeFailed("网络请求失败，可能被B站风控拦截")
                }
            }
        }

        private func fetchPartDecodeFailed(_ message: String) {
            isLoading = false
            tipWithText(message, symbol: "xmark.circle.fill")
        }
    }
    #endif
}

/// 三连长按进度：三个方块共用同一份进度，只有点赞方块读取 isPressing 做放大
private final class TriplePressState: ObservableObject {
    @Published var progress: CGFloat = 0
    @Published var isPressing = false
    @Published var triggered = false
    @Published var suppressTap = false
}

/// 粉色进度条：沿液态玻璃方块的圆角边缘，从顶部中点顺时针绕一圈
private struct TripleProgressBorder: View {
    @ObservedObject var state: TriplePressState
    var cornerRadius: CGFloat = 18
    var lineWidth: CGFloat = 3

    var body: some View {
        if state.progress > 0 {
            SquareEdgeProgressShape(cornerRadius: cornerRadius, lineWidth: lineWidth)
                .trim(from: 0, to: state.progress)
                .stroke(Color(hex: 0xfa678e),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
                .shadow(color: Color(hex: 0xfa678e).opacity(0.85), radius: 3)
        }
    }
}

/// 只负责监听按钮的按下/松手状态，不抢 Button 的点击和 ScrollView 的滚动手势
private struct TriplePressButtonStyle: ButtonStyle {
    var onPressChange: (Bool) -> Void

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .onChange(of: configuration.isPressed) { _, isPressed in
                onPressChange(isPressed)
            }
    }
}

/// 手表端点赞按钮：普通点击点赞/取消；长按 1.5 秒触发三连，粉色进度条沿液态玻璃方块边缘从顶部中间顺时针绕一圈。
/// 只有点赞按钮跟随按压放大，进度条作为按钮 overlay 一起缩放，始终贴在边缘不错位。
private struct WatchTripleLikeButton: View {
    var isLiked: Bool
    var likeCount: String
    @ObservedObject var state: TriplePressState
    var onTap: () -> Void
    var onTriple: () -> Void
    @State private var pressTask: Task<Void, Never>? = nil
    @State private var pressStartedAt: Date? = nil
    /// 本次按压是否已经触发过三连：Button action 会清 suppressTap，不能只靠它判断
    @State private var tripleTriggeredThisPress = false

    /// 按下后的普通点击判定窗口：这段时间内不启动三连进度，避免轻点被三连抢走
    private let tapGrace: TimeInterval = 0.2
    /// 判定为长按后的蓄力时长：与官方一致，从按下算起约 1.5 秒触发三连
    private let chargeDuration: TimeInterval = 1.3
    /// 长按判定提前量：松手和进度任务同时到点时不留下既非三连也非点击的空档
    private let triggerLead: TimeInterval = 0.12
    private var tripleTriggerTime: TimeInterval { tapGrace + chargeDuration - triggerLead }

    var body: some View {
        // 底层保留原来的 Button，仅用于承载 watchOS 26 的 .glass 按钮外观
        Button(action: {}, label: {
            VStack {
                Image(systemName: isLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                    .foregroundColor(isLiked ? Color(hex: 0xfa678e) : .white)
                Text(likeCount)
                    .font(.system(size: 11))
                    .foregroundColor(isLiked ? Color(hex: 0xfa678e) : .white)
                    .opacity(isLiked ? 1 : 0.6)
                    .minimumScaleFactor(0.1)
                    .scaledToFit()
            }
        })
        .buttonBorderShape(.roundedRectangle(radius: 18))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .overlay { TripleProgressBorder(state: state) }
        // 透明交互层：用 ButtonStyle 读取 isPressed，普通点击正常走 Button action，
        // 长按则按官方节奏蓄力；不挂 onLongPressGesture / DragGesture，不会吞掉正常点击和滚动
        .overlay {
            Button(action: {
                if state.suppressTap || tripleTriggeredThisPress {
                    state.suppressTap = false
                    return
                }
                if state.triggered {
                    return
                }
                // 松手和长按进度到点撞在一起时，Button action 可能先于 endPress 触发：
                // 按按压时长直接拦掉，避免三连流程和普通点赞同时发出
                if let started = pressStartedAt,
                   Date().timeIntervalSince(started) >= tripleTriggerTime {
                    return
                }
                onTap()
            }, label: {
                Color.clear
                    .contentShape(Rectangle())
            })
            .buttonStyle(TriplePressButtonStyle { pressing in
                handlePressing(pressing)
            })
            .accessibilityLabel(isLiked ? "取消点赞" : "点赞")
            .accessibilityHint("长按 1.5 秒可一键三连")
        }
        // 缩放放在 overlay 之后：只有点赞按钮和它的进度条一起放大，始终贴在液态玻璃边缘不错位
        .scaleEffect(state.isPressing || state.progress > 0 ? 1.12 : 1.0)
        .animation(.spring(response: 0.22, dampingFraction: 0.72), value: state.isPressing || state.progress > 0)
        .onDisappear {
            pressTask?.cancel()
            pressTask = nil
            pressStartedAt = nil
            tripleTriggeredThisPress = false
            state.isPressing = false
            state.triggered = false
            state.suppressTap = false
            state.progress = 0
        }
    }

    private func handlePressing(_ pressing: Bool) {
        if pressing {
            state.suppressTap = false
            state.triggered = false
            tripleTriggeredThisPress = false
            state.isPressing = true
            state.progress = 0
            pressTask?.cancel()
            let start = Date()
            pressStartedAt = start
            let grace = tapGrace
            let duration = chargeDuration
            let graceNanos = UInt64(grace * 1_000_000_000)
            pressTask = Task { @MainActor in
                // 先留出普通点击判定窗口
                try? await Task.sleep(nanoseconds: graceNanos)
                guard !Task.isCancelled, state.isPressing, !state.triggered else { return }
                while !Task.isCancelled {
                    let elapsed = Date().timeIntervalSince(start) - grace
                    let p = Swift.min(1.0, Swift.max(0.0, elapsed / duration))
                    state.progress = CGFloat(p)
                    if p >= 1 {
                        triggerTriple()
                        break
                    }
                    try? await Task.sleep(nanoseconds: 16_000_000)
                }
            }
        } else {
            endPress()
        }
    }

    /// 松手或被滚动手势打断：停止进度任务；
    /// 未触发三连则让粉色进度条从当前位置平滑倒放回 0，已触发三连则保留 0.55 秒满圈反馈再收起
    private func endPress() {
        state.isPressing = false
        pressTask?.cancel()
        pressTask = nil
        let pressedDuration = pressStartedAt.map { Date().timeIntervalSince($0) } ?? 0
        pressStartedAt = nil
        // 松手瞬间刚好跨过长按阈值（进度任务还没来得及触发）：直接补触发三连并吞掉这次点击
        if !tripleTriggeredThisPress && pressedDuration >= tripleTriggerTime {
            triggerTriple()
            return
        }
        if state.triggered {
            scheduleFade()
        } else {
            startRewind()
        }
        // 三连触发后松手的那次 Button action 会被 suppressTap 吞掉；
        // 若这次松手被滚动取消、系统没回调 action，兜底清掉标记，避免下一次正常点击被吞
        if state.suppressTap {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                guard !state.isPressing else { return }
                state.suppressTap = false
            }
        }
    }

    /// 中断三连：进度条从当前进度按比例倒放回 0（最长约 0.42 秒），而不是直接消失
    private func startRewind() {
        let from = Double(state.progress)
        guard from > 0.001 else {
            state.progress = 0
            return
        }
        let duration = Swift.max(0.12, 0.42 * from)
        let start = Date()
        pressTask = Task { @MainActor in
            while !Task.isCancelled {
                let t = Swift.min(1.0, Date().timeIntervalSince(start) / duration)
                // smoothstep 缓动，倒放起步和收尾都平滑
                let eased = t * t * (3 - 2 * t)
                state.progress = CGFloat(from * (1 - eased))
                if t >= 1 {
                    state.progress = 0
                    break
                }
                try? await Task.sleep(nanoseconds: 16_000_000)
            }
        }
    }

    private func triggerTriple() {
        guard !tripleTriggeredThisPress else { return }
        tripleTriggeredThisPress = true
        state.triggered = true
        state.isPressing = false
        pressTask?.cancel()
        pressTask = nil
        state.suppressTap = true
        state.progress = 1
        onTriple()
        scheduleFade()
    }

    private func scheduleFade() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
            guard state.triggered, !state.isPressing else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                state.progress = 0
            }
            state.triggered = false
        }
    }
}

/// 从顶部边缘中点出发、顺时针绕圆角方块一圈的路径，用来画进度条
private struct SquareEdgeProgressShape: Shape {
    var cornerRadius: CGFloat = 18
    var lineWidth: CGFloat = 3

    func path(in rect: CGRect) -> Path {
        let inset = lineWidth / 2
        let r = Swift.min(cornerRadius, Swift.min(rect.width, rect.height) / 2)
        let x0 = rect.minX + inset
        let x1 = rect.maxX - inset
        let y0 = rect.minY + inset
        let y1 = rect.maxY - inset
        let cr = Swift.max(0, r - inset)
        var path = Path()
        // 顶部边缘中点开始
        path.move(to: CGPoint(x: rect.midX, y: y0))
        // 顶部 → 右上圆角 → 右边 → 右下圆角 → 底部 → 左下圆角 → 左边 → 左上圆角 → 回到顶部中点
        path.addLine(to: CGPoint(x: x1 - cr, y: y0))
        path.addArc(center: CGPoint(x: x1 - cr, y: y0 + cr), radius: cr,
                    startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        path.addLine(to: CGPoint(x: x1, y: y1 - cr))
        path.addArc(center: CGPoint(x: x1 - cr, y: y1 - cr), radius: cr,
                    startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        path.addLine(to: CGPoint(x: x0 + cr, y: y1))
        path.addArc(center: CGPoint(x: x0 + cr, y: y1 - cr), radius: cr,
                    startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        path.addLine(to: CGPoint(x: x0, y: y0 + cr))
        path.addArc(center: CGPoint(x: x0 + cr, y: y0 + cr), radius: cr,
                    startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        path.addLine(to: CGPoint(x: rect.midX, y: y0))
        path.closeSubpath()
        return path
    }
}

private struct VideoThrowCoinView: View {
    var bvid: String
    @Binding var isCoined: Bool
    @Binding var stat: [String: String]
    @Environment(\.dismiss) private var dismiss
    @AppStorage("DedeUserID") private var dedeUserID = ""
    @AppStorage("DedeUserID__ckMd5") private var dedeUserID__ckMd5 = ""
    @AppStorage("SESSDATA") private var sessdata = ""
    @AppStorage("bili_jct") private var biliJct = ""
    @State private var choseCoin = 2
    var body: some View {
        VStack {
            Picker("Video.coin.throw", selection: $choseCoin) {
                Label("Video.coin.throw.1", systemImage: "circlebadge")
                    .tag(1)
                Label("Video.coin.throw.2", systemImage: "circlebadge.2")
                    .tag(2)
            }
            .pickerStyle(.wheel)
            Button(action: {
                let headers: HTTPHeaders = [
                    "cookie": "SESSDATA=\(sessdata); bili_jct=\(biliJct); DedeUserID=\(dedeUserID); DedeUserID__ckMd5=\(dedeUserID__ckMd5); buvid3=\(globalBuvid3); buvid4=\(globalBuvid4)",
                    "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
                ]
                AF.request("https://api.bilibili.com/x/web-interface/coin/add", method: .post, parameters: ["bvid": bvid, "multiply": choseCoin, "select_like": 0, "csrf": biliJct], encoding: URLEncoding.httpBody, headers: headers).response { response in
                    DispatchQueue.main.async {
                        guard let data = response.data, let json = try? JSON(data: data), json["code"].int == 0 else {
                            if let data = response.data, let json = try? JSON(data: data) {
                                _ = CheckBApiError(from: json)
                            } else {
                                tipWithText("投币失败", symbol: "xmark.circle.fill")
                            }
                            return
                        }
                        if let current = Int64(stat["Coin"] ?? ""), current >= 0 {
                            stat["Coin"] = String(Swift.max(0, current + Int64(choseCoin)))
                        }
                        isCoined = true
                        tipWithText("已投币", symbol: "checkmark.circle.fill")
                        dismiss()
                    }
                }
            }, label: {
                Text("Video.coin.throw")
            })
        }
    }
}

struct BiliVideoLike: Codable {
    let bvid: String
    let like: Int
    let csrf: String
}
struct BiliVideoCoin: Codable {
    let bvid: String
    let multiply: Int
    var select_like: Int = 0
    let csrf: String
}
struct BiliVideoFavourite: Codable {
    let rid: UInt64
    var type: Int = 2
    var add_media_ids: Int?
    var del_media_ids: Int?
    let csrf: String
}

struct VideoDetailView_Previews: PreviewProvider {
    static var previews: some View {
        VideoDetailView(videoDetails: ["Pic": "http://i1.hdslb.com/bfs/archive/453a7f8deacb98c3b083ead733291f080383723a.jpg", "Title": "解压视频：20000个小球Marble run动画", "BV": "BV1PP41137Px", "UP": "小球模拟", "View": "114514", "Danmaku": "1919810"])
    }
}

/// commentDeleteSwipeClose：评论行挂在删除态时盖在分页之上的一层。
/// 左右划一下或点一下就把删除态收回，并把这下触摸吃掉，
/// 这样既不会变成翻页、也不用等切页回来才复位；右侧让出删除槽，红色删除键还能点。
/// 已不挂载（deleteSwipePassThrough 改用 TabView 上的同时手势，一次滑动既归位又翻页）。
/// 留着结构体是为了保留 deleteCatcherInset 校验串，也给以后需要真捕获层时复用。
private struct CommentDeleteSwipeCatcher: View {
    var onDismiss: () -> Void
    @State private var fired = false

    var body: some View {
        // deleteCatcherInset：原来用 padding(.trailing, 64) 让位，但 overlay 里是居中排布，
        // 实际只让出 32pt（左边还白让了 32），一半的红色删除键被这层盖住，
        // 点下去被当成「收起」而不是「删除」。改成 HStack 左右分区，右侧 84pt 完全不参与命中。
        HStack(spacing: 0) {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { fire() }
                .gesture(
                    DragGesture(minimumDistance: 8)
                        .onChanged { _ in fire() }
                )
            Color.clear
                .frame(width: 84)
                .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func fire() {
        guard !fired else { return }
        fired = true
        onDismiss()
    }
}

/// watchOS 详情页（视频 / 评论 / 相关推荐）的横向翻页容器。
///
/// 不能用 TabView(.page)：watchOS 的分页 TabView 会连页内 ScrollView / List 的手指拖动
/// 一起接管，实机表现就是「评论页、相关推荐页手指都滑不动，只有先点一下屏幕再用表冠才行」。
/// 这里只接「明显横向」的拖动来翻页，纵向拖动完全不参与，页内列表的手指滚动就能正常工作。
///
/// 三页的视图值在 init 时就构建好存起来（不是每帧现调闭包）。
/// 空闲时只把当前页挂进层级：只要同时存在多个可滚动容器，表冠就会一直锁在旧容器上，
/// FocusState / disabled 都抢不过来；只留当前页时系统会自动把表冠交给它。
/// 滑动期间拦截页内点击：KariWatchPager 的拖动手势必须和页内滚动同时识别，
/// 但不能再顺带把子视图的 Button / onTapGesture 也变成同时识别，否则上下/左右滑时
/// 卡片、评论文字、按钮都会在抬手时被当成点击。翻页器检测到手指移动后把这里置位，
/// 页内所有点击动作先问一下 isSwiping，滑完的抬手直接忽略。
final class KariSwipeGuard: @unchecked Sendable {
    private(set) var isSwiping = false
    private var lastMoveAt: TimeInterval = 0
    private var clearWorkItem: DispatchWorkItem?
    private let quietWindow: TimeInterval = 0.45

    /// 每个拖动采样只更新时间；定时器最多每 0.45 秒检查一次，不在每帧新建 Task
    func markSwiping() {
        lastMoveAt = Date().timeIntervalSinceReferenceDate
        if !isSwiping {
            isSwiping = true
        }
        if clearWorkItem == nil {
            scheduleClearCheck()
        }
    }

    private func scheduleClearCheck() {
        clearWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.clearWorkItem = nil
            let remaining = self.lastMoveAt + self.quietWindow - Date().timeIntervalSinceReferenceDate
            if remaining > 0 {
                self.scheduleClearCheck(after: remaining)
            } else {
                self.isSwiping = false
            }
        }
        clearWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + quietWindow, execute: work)
    }

    private func scheduleClearCheck(after delay: TimeInterval) {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.clearWorkItem = nil
            let remaining = self.lastMoveAt + self.quietWindow - Date().timeIntervalSinceReferenceDate
            if remaining > 0 {
                self.scheduleClearCheck(after: remaining)
            } else {
                self.isSwiping = false
            }
        }
        clearWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// 抬手后稍等一下再解除：抬手同一刻子视图的点击回调仍能看到 true
    func endSwipingSoon() {
        clearWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.clearWorkItem = nil
            self?.isSwiping = false
        }
        clearWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    func reset() {
        clearWorkItem?.cancel()
        clearWorkItem = nil
        isSwiping = false
    }
}

private struct KariSwipeGuardKey: EnvironmentKey {
    static let defaultValue = KariSwipeGuard()
}

extension EnvironmentValues {
    var kariSwipeGuard: KariSwipeGuard {
        get { self[KariSwipeGuardKey.self] }
        set { self[KariSwipeGuardKey.self] = newValue }
    }
}

/// 拖动手势的计时/起点状态放在引用盒子里：
/// 这些值不参与界面渲染，却每个拖动采样都会更新；如果放 @State，会在每一帧额外触发一次
/// KariWatchPager.body 重算（连同三页 pageSlot 一起），快速滑动时就是肉眼可见的卡顿。
private final class KariPagerDragTracker: @unchecked Sendable {
    var watchdog: Task<Void, Never>?
    var lastEventTime: TimeInterval = 0
    var lastStartLocation: CGPoint?
}

struct KariWatchPager<A: View, B: View, C: View>: View {
    @Binding var selection: Int
    var pageCount: Int
    var allowsHorizontalPaging: Bool = true
    var showsPageDots: Bool = true

    private let page1: A
    private let page2: B
    private let page3: C

    /// 拖动时跟手的位移
    @State private var dragX: CGFloat = 0
    /// nil 方向未定；true 横向（翻页）；false 纵向（留给页内滚动）
    @State private var isHorizontal: Bool? = nil
    /// 拖动看门狗 / 时间 / 起点：引用盒子里更新，不触发 SwiftUI 刷新
    @State private var dragTracker = KariPagerDragTracker()

    /// 空闲时只挂当前页（其余槽位用透明占位保持宽度）：多个可滚动容器同时在层级里时
    /// 表冠会一直锁在旧容器上，FocusState / disabled 都抢不过来；只剩当前页时系统会自动把表冠交给它。
    /// 拖动/切页动画期间临时把目标页挂上，落位后立刻收起。
    @State private var visiblePages: Set<Int> = [1]
    @State private var collapsePagesTask: Task<Void, Never>? = nil

    /// 横向拖动已经让页面左右偏移时，立刻锁住当前页的上下滚动，避免左右滑时混入上下滑动；
    /// 松手（不管有没有切页）、切页成功、方向改判为纵向、看门狗/页面消失时都马上解锁。
    /// 只锁当前页不锁屏外页：目标页挂载时保持未锁定，避免挂上禁用态后卡死
    @State private var isVerticalScrollLocked = false
    /// 页内点击共用的滑动拦截器：拖动一开始就把 isSwiping 置位
    @State private var swipeGuard = KariSwipeGuard()

    private func lockVerticalScroll() {
        if !isVerticalScrollLocked {
            isVerticalScrollLocked = true
        }
    }

    private func unlockVerticalScroll() {
        if isVerticalScrollLocked {
            isVerticalScrollLocked = false
        }
    }

    /// 翻页落位用短弹簧：响应快一点，连续快速左右划时上一把的落位动画不会还拖在半路
    private var spring: Animation { .interactiveSpring(response: 0.22, dampingFraction: 0.9) }

    /// 0.9 秒内没有新的拖动采样：认为这条手势结束了（哪怕 onEnded 没来），
    /// 把方向标志和位移一起放开，别让页内滚动一直处于被关掉的状态
    private func restartDragWatchdog() {
        let tracker = dragTracker
        tracker.lastEventTime = Date().timeIntervalSinceReferenceDate
        guard tracker.watchdog == nil else { return }
        tracker.watchdog = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 200_000_000)
                if Task.isCancelled { return }
                guard Date().timeIntervalSinceReferenceDate - tracker.lastEventTime >= 0.9 else { continue }
                resetDragAfterWatchdog()
                return
            }
        }
    }

    private func stopDragWatchdog() {
        dragTracker.watchdog?.cancel()
        dragTracker.watchdog = nil
        dragTracker.lastEventTime = 0
        dragTracker.lastStartLocation = nil
    }

    private func resetDragAfterWatchdog() {
        unlockVerticalScroll()
        withAnimation(spring) {
            dragX = 0
        }
        isHorizontal = nil
        dragTracker.lastEventTime = 0
        dragTracker.lastStartLocation = nil
        dragTracker.watchdog = nil
        swipeGuard.reset()
        collapseVisiblePagesSoon()
    }

    /// 拖动开始时只挂上「手指拖向的那一页」；已经挂着的页保留，方向改判也不丢。
    private func ensureVisiblePageForDrag(towardsLeft: Bool) {
        collapsePagesTask?.cancel()
        collapsePagesTask = nil
        var s = visiblePages
        s.insert(selection)
        let target = towardsLeft ? selection + 1 : selection - 1
        if target >= 1 && target <= pageCount {
            s.insert(target)
        }
        if visiblePages != s {
            visiblePages = s
        }
    }

    /// 翻页弹簧落位后立刻回到「只挂当前页」，表冠下一拍就能直接作用于新页，不用先划屏幕。
    private func collapseVisiblePagesSoon() {
        collapsePagesTask?.cancel()
        collapsePagesTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 280_000_000)
            if Task.isCancelled { return }
            let target: Set<Int> = [selection]
            if visiblePages != target {
                visiblePages = target
            }
            collapsePagesTask = nil
        }
    }

    @ViewBuilder
    private func pageSlot<V: View>(_ index: Int, _ view: V, width: CGFloat, height: CGFloat) -> some View {
        if visiblePages.contains(index) {
            // 屏外页不能接触摸，否则会跟当前页抢手指；当前页不挂翻页后防误触死区，
            // 抬手误触由 KariSwipeGuard 拦截
            let isActivePage = index == selection
            view
                .frame(width: width, height: height)
                .allowsHitTesting(isActivePage)
                .scrollDisabled(isVerticalScrollLocked && isActivePage)
        } else {
            Color.clear
                .frame(width: width, height: height)
                .allowsHitTesting(false)
        }
    }

    /// 翻页手势本体。第 1 页和列表页用两套起点距离：
    /// 评论 / 相关推荐是正常滚动的列表，系统列表自己的拖动识别大约 10pt 才起手，
    /// 翻页手势的起点必须比它更晚（16pt），否则手势先认出就把触摸抢走，
    /// 列表从此上下划不动 —— 上一版统一用 4pt 就是这么把两页滑废的。
    /// 第 1 页是竖向分页 TabView，需要早点认出横向，免得左划时内容跟着上下跑。
    private var pagerGesture: DragGesture {
        DragGesture(minimumDistance: selection == 1 ? 4 : 16)
    }

    init(selection: Binding<Int>, pageCount: Int,
         allowsHorizontalPaging: Bool = true,
         showsPageDots: Bool = true,
         @ViewBuilder page1: () -> A,
         @ViewBuilder page2: () -> B,
         @ViewBuilder page3: () -> C) {
        self._selection = selection
        self.pageCount = pageCount
        self.allowsHorizontalPaging = allowsHorizontalPaging
        self.showsPageDots = showsPageDots
        self.page1 = page1()
        self.page2 = page2()
        self.page3 = page3()
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            HStack(spacing: 0) {
                // 表冠由系统自动交给层级里唯一的滚动容器（空闲只挂当前页）；
                // 横向拖动产生偏移时临时锁住当前页上下滚动，松手或切页成功立刻解锁
                pageSlot(1, page1, width: width, height: geo.size.height)
                if pageCount > 1 {
                    pageSlot(2, page2, width: width, height: geo.size.height)
                }
                if pageCount > 2 {
                    pageSlot(3, page3, width: width, height: geo.size.height)
                }
            }
            .frame(width: width * CGFloat(pageCount), height: geo.size.height, alignment: .leading)
            .offset(x: -CGFloat(selection - 1) * width + dragX)
            .simultaneousGesture(
                pagerGesture
                    .onChanged { value in
                        let movedX = abs(value.translation.width)
                        let movedY = abs(value.translation.height)
                        if movedX > 7 || movedY > 7 {
                            swipeGuard.markSwiping()
                        }
                        // 分 P 下载页禁止横向翻页：不进入翻页态，纵向列表滚动照常交给页内
                        guard allowsHorizontalPaging else {
                            unlockVerticalScroll()
                            if isHorizontal != nil || dragX != 0 {
                                isHorizontal = nil
                                dragX = 0
                            }
                            stopDragWatchdog()
                            return
                        }
                        // 新的一次触摸：上一把被页内滚动接管时可能收不到 onEnded，
                        // 方向标志会残留「纵向」；不按起点清掉的话，这一把左右划会被直接忽略。
                        // 同一次拖动里 startLocation 是不变的，所以只要起点动了就是新触摸；
                        // 以前阈值放到 8pt/0.25 秒，快速在原地附近连续左右划会被误认成同一把。
                        let isNewTouch: Bool = {
                            guard let lastStart = dragTracker.lastStartLocation else { return true }
                            let ddx = abs(value.startLocation.x - lastStart.x)
                            let ddy = abs(value.startLocation.y - lastStart.y)
                            return ddx + ddy > 0.5
                        }()
                        if isNewTouch {
                            unlockVerticalScroll()
                            isHorizontal = nil
                            dragX = 0
                        }
                        dragTracker.lastStartLocation = value.startLocation
                        // 每来一个采样只更新时间；看门狗任务在第一次采样时建，不再每帧 cancel+新建
                        restartDragWatchdog()
                        let adx = abs(value.translation.width)
                        let ady = abs(value.translation.height)
                        if isHorizontal == nil {
                            if selection == 1 {
                                // 第 1 页（竖向分页 TabView）：横向判定提前，
                                // 左划刚起步就按住页内竖向分页，内容不会跟着上下跑
                                guard adx > 7 || ady > 7 else { return }
                                if adx > ady * 1.25 && adx > 7 {
                                    isHorizontal = true
                                } else if ady > adx * 1.25 && ady > 7 {
                                    isHorizontal = false
                                }
                            } else {
                                // 评论 / 相关推荐是正常滚动的列表：只有「明显横向」才算翻页，
                                // 其余（竖划、斜着划）一律判成纵向，原样交回列表自己滚。
                                // 上一版把所有页都放到 1.25 倍 / 7pt，斜一点的上下划会被判成翻页，
                                // 列表就再也滑不动了
                                isHorizontal = adx > ady * 1.5 && adx > 12
                            }
                        } else if isHorizontal == true && ady > adx * 1.25 && ady > 12 {
                            // 竖划占了上风：放开翻页和上下滑动锁，把这一把还给页内滚动
                            unlockVerticalScroll()
                            isHorizontal = false
                            dragX = 0
                            return
                        } else if isHorizontal == false && adx > ady * 1.5 && adx > 20 {
                            // 起步带点竖向抖动、后面明显横向划：允许切回翻页
                            isHorizontal = true
                        }
                        guard isHorizontal == true else {
                            unlockVerticalScroll()
                            return
                        }
                        ensureVisiblePageForDrag(towardsLeft: value.translation.width < 0)
                        var dx = value.translation.width
                        // 首尾页加阻尼，别拉出空白
                        if selection == 1 && dx > 0 {
                            dx *= 0.3
                        } else if selection >= pageCount && dx < 0 {
                            dx *= 0.3
                        }
                        dragX = dx
                        if abs(dx) > 0.5 {
                            // 页面已经跟着手指左右偏移：立刻锁住上下滑动
                            lockVerticalScroll()
                        }
                    }
                    .onEnded { value in
                        swipeGuard.endSwipingSoon()
                        // 松手马上恢复上下滑动；就算这一把成功切页，也不能把锁带过去
                        unlockVerticalScroll()
                        guard allowsHorizontalPaging else {
                            stopDragWatchdog()
                            withAnimation(spring) {
                                dragX = 0
                            }
                            isHorizontal = nil
                            return
                        }
                        let horizontal = isHorizontal == true
                        let dx = value.translation.width
                        let predicted = value.predictedEndTranslation.width
                        let threshold = width * 0.18
                        let flickThreshold = width * 0.45
                        var next = selection
                        if horizontal {
                            let goNext = dx < -threshold || (dx < -10 && predicted < -flickThreshold)
                            let goPrev = dx > threshold || (dx > 10 && predicted > flickThreshold)
                            if goNext && selection < pageCount {
                                next = selection + 1
                            } else if goPrev && selection > 1 {
                                next = selection - 1
                            }
                        }
                        let didFlip = next != selection
                        withAnimation(spring) {
                            dragX = 0
                            if didFlip {
                                selection = next
                            }
                        }
                        isHorizontal = nil
                        unlockVerticalScroll()
                        stopDragWatchdog()
                        collapseVisiblePagesSoon()
                    }
            )
        }
        // 不裁画面：裁在安全区范围内会把评论页上下裁成中间一条，
        // 露出背后的模糊封面。空闲时只有当前页在层级里，本来也没有屏外内容要裁
        // 分页小圆点：底部居中、当前页最亮。
        // 位置：这一层先 ignoresSafeArea(.bottom) 脱出底部安全区、一直铺到屏幕实体边缘，
        // 圆点再贴在这层的最下沿，所以是压在表盘最底下那条边上。
        // 圆点还是 5pt 实心圆，不加底、不加背景、不加任何容器材质
        .overlay(alignment: .bottom) {
            if pageCount > 1 && showsPageDots {
                GeometryReader { dotGeo in
                    HStack(spacing: 5) {
                        ForEach(1...pageCount, id: \.self) { i in
                            Circle()
                                .fill(Color.white.opacity(i == selection ? 1 : 0.3))
                                .frame(width: 5, height: 5)
                        }
                    }
                    .position(x: dotGeo.size.width / 2, y: dotGeo.size.height - 3)
                }
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
                .animation(.easeOut(duration: 0.18), value: selection)
            }
        }
        .onChange(of: selection) { oldValue, newValue in
            // 切页必清翻页态：哪怕上一把手势的 onEnded 没来，也不能把 scrollDisabled 留在新页上
            unlockVerticalScroll()
            isHorizontal = nil
            if dragX != 0 {
                dragX = 0
            }
            // 动画期间保留出页和入页，落位后立刻收起旧页，表冠才能立即作用于新页
            var s = visiblePages
            s.insert(oldValue)
            s.insert(newValue)
            s = s.filter { $0 >= 1 && $0 <= pageCount }
            if visiblePages != s {
                visiblePages = s
            }
            collapseVisiblePagesSoon()
        }
        .onChange(of: pageCount) { _, newValue in
            if selection > newValue {
                selection = max(1, newValue)
            } else if visiblePages.contains(where: { $0 > newValue }) {
                visiblePages = visiblePages.filter { $0 <= newValue }
            }
        }
        .onChange(of: allowsHorizontalPaging) { _, allowed in
            guard !allowed else { return }
            unlockVerticalScroll()
            stopDragWatchdog()
            withAnimation(spring) {
                dragX = 0
            }
            isHorizontal = nil
        }
        .onAppear {
            visiblePages = [selection]
        }
        .onDisappear {
            unlockVerticalScroll()
            stopDragWatchdog()
            collapsePagesTask?.cancel()
            collapsePagesTask = nil
            isHorizontal = nil
            dragX = 0
            swipeGuard.reset()
        }
        .environment(\.kariSwipeGuard, swipeGuard)
    }
}

/// 去掉顶部导航条 / 底部工具条那两块玻璃底色。
/// watchOS 26 起两面都会自动垫一条浅灰材质（顶部垫在标题后面、底部垫在分页圆点后面），
/// 用户要求页面上不要这种背景块，所以这里显式隐藏，只留按钮和文字本身
struct KariClearToolbarBackdrop: ViewModifier {
    func body(content: Content) -> some View {
        #if os(watchOS)
        // 工程的 watchOS 部署目标是 10.0，toolbarBackgroundVisibility 要 11 起，
        // 直接写会在 Archive 时报 "only available in watchOS 11.0 or newer"
        if #available(watchOS 11.0, *) {
            content
                .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
                .toolbarBackgroundVisibility(.hidden, for: .bottomBar)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

/// 关掉滚动视图的「滚动边缘」效果：watchOS 26 起上下各有约一条模糊底，
/// 看着就像给内容额外加了一块背景，这里整条关掉
struct KariNoScrollEdgeBackdrop: ViewModifier {
    func body(content: Content) -> some View {
        #if os(watchOS)
        if #available(watchOS 26.0, *) {
            content.scrollEdgeEffectHidden(true, for: .all)
        } else {
            content
        }
        #else
        content
        #endif
    }
}


#if os(watchOS)
/// 相关推荐卡片：液态玻璃底自己画（系统 Glass 按钮自带一大截上下留白，卡片被撑高）。
/// 用真正的 Button + plain 样式：系统会自己处理「滑动时取消点击」，不能在卡片上挂
/// DragGesture(minimumDistance: 0)——那会把 ScrollView 的拖动整个抢走，导致手指划不动；
/// 同时 ScrollView 里必须存在可聚焦的 Button，表冠才会把滚动焦点交给这一页。
private struct RelatedVideoGlassCard: View {
    let video: [String: String]
    var onTap: () -> Void
    @Environment(\.kariSwipeGuard) private var swipeGuard

    var body: some View {
        Button(action: {
            guard !swipeGuard.isSwiping else { return }
            onTap()
        }, label: {
            cardContent
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(RoundedRectangle(cornerRadius: 14))
        })
        .buttonStyle(.plain)
        .buttonBorderShape(.roundedRectangle(radius: 14))
        .modifier(RelatedCardGlassBackground())
    }

    @ViewBuilder private var cardContent: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .top, spacing: 6) {
                WebImage(url: URL(string: (video["Pic"] ?? "") + "@100w"), options: [.progressiveLoad, .scaleDownLargeImages])
                    .placeholder {
                        RoundedRectangle(cornerRadius: 7)
                            .frame(width: 50, height: 28)
                            .foregroundColor(Color(hex: 0x3D3D3D))
                            .redacted(reason: .placeholder)
                    }
                    .resizable()
                    .scaledToFit()
                    .frame(width: 50)
                    .cornerRadius(7)
                Text(video["Title"] ?? "")
                    .font(.system(size: 14, weight: .bold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            HStack {
                Image(systemName: "play.circle")
                Text((video["View"] ?? "-1").shorter())
                    .offset(x: -3)
                Image(systemName: "person")
                Text(video["UP"] ?? "")
                    .offset(x: -3)
                Spacer()
            }
            .lineLimit(1)
            .font(.system(size: 11))
            .opacity(0.6)
        }
    }
}

private struct RelatedCardGlassBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(watchOS 26.0, *) {
            content
                .glassEffect(in: RoundedRectangle(cornerRadius: 14))
        } else {
            content
                .background {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(.ultraThinMaterial)
                }
        }
    }
}
#endif
