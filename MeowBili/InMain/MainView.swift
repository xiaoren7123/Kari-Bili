//
//
//  MainView.swift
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

import SwiftUI
import Dynamic
import Alamofire
import SwiftyJSON
import DarockFoundation
import SDWebImageSwiftUI

struct MainView: View {
    @Binding var mainTabSelection: Int
    @Namespace public var imageAnimation
    @AppStorage("DedeUserID") private var dedeUserID = ""
    @AppStorage("DedeUserID__ckMd5") private var dedeUserID__ckMd5 = ""
    @AppStorage("SESSDATA") private var sessdata = ""
    @AppStorage("bili_jct") private var biliJct = ""
    @AppStorage("CachedBiliTicket") private var cachedBiliTicket = ""
    @AppStorage("IsShowNetworkFixing") private var isShowNetworkFixing = true
    @State private var userFaceUrl = ""
    @State private var username = ""
    @State private var userSign = ""
    @State private var isNetworkFixPresented = false
    @State private var isLoginPresented = false
    @State private var userList1: [Any] = []
    @State private var userList2: [Any] = []
    @State private var userList3: [Any] = []
    @State private var userList4: [Any] = []
    @State private var isNewUserPresenting = false
    @State private var festivalType = FestivalType.normal
    var body: some View {
        #if !os(watchOS)
        MainViewMain()
            .navigationBarTitleDisplayMode(.large)
            .sheet(isPresented: $isNetworkFixPresented, content: { NetworkFixView() })
            .sheet(isPresented: $isLoginPresented, content: { LoginView() })
            .sheet(isPresented: $isNewUserPresenting, content: { LoginView() })
        #else
        MainViewMain()
            .navigationBarTitleDisplayMode(.large)
            .sheet(isPresented: $isNetworkFixPresented, content: { NetworkFixView() })
            .sheet(isPresented: $isLoginPresented, content: { LoginView() })
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink(destination: { SearchMainView() }, label: {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(.accentColor)
                    })
                    .accessibilityIdentifier("SearchButton")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Group {
                        switch festivalType {
                        case .normal:
                            Button(action: {
                                mainTabSelection = 2
                            }, label: {
                                if dedeUserID != "" && userFaceUrl != "" {
                                    WebImage(url: URL(string: userFaceUrl + "@60w"))
                                        .resizable()
                                        .frame(width: 30)
                                        .clipShape(Circle())
                                } else {
                                    Image(systemName: "person")
                                        .foregroundColor(.accentColor)
                                }
                            })
                            .buttonStyle(.borderless)
                        case .fools:
                            NavigationLink(destination: {
                                Text("🤡\n愚人节快乐！")
                            }, label: {
                                Text("🤡")
                            })
                        case .newyr:
                            NavigationLink(destination: {
                                Text("咔哩喵哩祝您新年快乐！")
                            }, label: {
                                Text("🧨")
                            })
                        case .birthday:
                            NavigationLink(destination: {
                                Text("生日快乐，\(username)！")
                            }, label: {
                                Text("🎂")
                            })
                        }
                    }
                }
            }
            .sheet(isPresented: $isNewUserPresenting, content: { LoginView() })
            .onAppear {
                if username == "" && dedeUserID != "" {
                    Task {
                        if let info = await BiliAPI.shared.userInfo() {
                            username = info.name
                            userSign = info.sign
                            userFaceUrl = info.face
                            let bd = info.birthday
                            if let mo = bd.split(separator: "-")[from: 0], let d = bd.split(separator: "-")[from: 1] {
                                if let imo = Int(mo), let id = Int(d), imo == Date.now.month && id == Date.now.day {
                                    festivalType = .birthday
                                }
                            }
                        }
                    }
                }
                if Date.now.month == 4 && Date.now.day == 1 {
                    festivalType = .fools
                } else if (Date.now.month == 1 && Date.now.day == 1) || todayIsChineseNewYear() {
                    festivalType = .newyr
                } else {
                    festivalType = .normal
                }
                
                func todayIsChineseNewYear() -> Bool {
                    let today = Date()
                    let chineseCalendar = Calendar(identifier: .chinese)
                    let components = chineseCalendar.dateComponents([.month, .day], from: today)
                    return components.month == 1 && components.day == 1
                }
            }
        #endif
    }
    struct MainViewMain: View {
        @AppStorage("DedeUserID") private var dedeUserID = ""
        @AppStorage("DedeUserID__ckMd5") private var dedeUserID__ckMd5 = ""
        @AppStorage("SESSDATA") private var sessdata = ""
        @AppStorage("bili_jct") private var biliJct = ""
        @AppStorage("UpdateTipIgnoreVersion") private var updateTipIgnoreVersion = ""
        @AppStorage("IsShowNetworkFixing") private var isShowNetworkFixing = true
        @AppStorage("IsShowKariSuggestions") private var isShowKariSuggestions = true
        @AppStorage("IsTipKariSuggestions") private var isTipKariSuggestions = true
        @AppStorage("IsLargeSuggestionStyle") private var isLargeSuggestionStyle = false
        /// 上一次的推荐流快照：App 被系统停掉重建 / 冷启动时第一帧就有内容，不闪空白加载卡
        @State private var videos: [[String: String]] = loadRecommendFeedSnapshot()
        @State private var notice = ""
        @State private var isNetworkFixPresented = false
        @State private var isFirstLoaded = false
        @State private var newMajorVer = ""
        @State private var isNewVerAvailable = false
        @State private var isShowDisableNewVerTip = false
        @State private var isLoadingNew = false
        @State private var isFailedToLoad = false
        @State private var showedAvidList = [UInt64]()
        @State private var freshCount = 0
        @State private var seenBvids = Set<String>()
        /// 最近推过的视频（跨启动保留），冷启动时先排掉，别原样再推一遍
        @State private var persistedShownBvids: [String] = UserDefaults.standard.stringArray(forKey: "RecommendShownBvids") ?? []
        @State private var isFeedFetchingNew = false
        @State private var hasReachedFeedBottom = false
        @State private var lastSwipeLoadTime = Date.distantPast
        /// 上一次真正发起"续拉新一批"的时刻：整表重新布局会重放最后一行的 onAppear，
        /// 靠这个冷却拦住那些伪加载（详见 LoadNewVideos 里的判断）
        @State private var lastFeedLoadAt = Date.distantPast
        @State private var kariSuggestions = [[String: String]]()
        @State private var isShowingAudioController = false
        /// 重建（呼出后台 / 控制中心）时第一帧就带着上次的视频页，不会先闪一下推荐首页再推回去
        @State private var pushingVideo: [String: String]? = loadLastWatchPage()
        var body: some View {
            ZStack {
                LargeFixedForm {
                    // coldStartNavTitleV6：这里原来套着 ScrollViewReader（更早还挂过 ScrollPosition），
                    // 两个都是为了「冷启动把列表钉回顶部」。结果是这一页不再是系统认得的普通列表：
                    // 其它页（动态、我的、设置…）都是裸 List + navigationTitle(.large)，首帧就是大字；
                    // 只有这一页会一进来就按折叠态画（图一：小号「推荐」、内容被顶上去几十点）。
                    // 现在包装全拆掉，滑动逻辑回到系统原生，首帧 offset 恒为 0 = 图二
                    List {
                        Section {
                            if debug {
                                Button(action: {
                                    tipWithText("Test")
                                }, label: {
                                    Text("Home.debug")
                                })
                            }
                            // watchNoticeRowMovedToAbout：公告挪到 设置 → 关于，表盘推荐页不再占一行
                            #if !os(watchOS)
                            if notice != "" {
                                NavigationLink(destination: { NoticeView() }, label: {
                                    Text(notice)
                                        .bold()
                                })
                            }
                            #endif
                            if newMajorVer != "" && isNewVerAvailable && updateTipIgnoreVersion != newMajorVer {
                                VStack {
                                    Text("版本 \(newMajorVer) 现已可用")
                                    if isShowDisableNewVerTip {
                                        Text("Home.update.skip")
                                            .font(.system(size: 12))
                                            .foregroundColor(.gray)
                                    }
                                }
                                .onTapGesture {
                                    if isShowDisableNewVerTip {
                                        updateTipIgnoreVersion = newMajorVer
                                    } else {
                                        isShowDisableNewVerTip = true
                                    }
                                }
                            }
                        }
                        #if os(watchOS)
                        if isShowingAudioController {
                            Section {
                                Button(action: {
                                    pShouldPresentAudioController = true
                                }, label: {
                                    HStack {
                                        Spacer()
                                        AudioVisualizerView()
                                        Text("播放中")
                                        Spacer()
                                    }
                                })
                            }
                        }
                        #endif
                        if isShowKariSuggestions && !kariSuggestions.isEmpty {
                            Section {
                                ForEach(0..<kariSuggestions.count, id: \.self) { i in
                                    VideoCard(kariSuggestions[i])
                                }
                            } header: {
                                Text("来自咔哩喵哩的推荐")
                                    .textCase(nil)
                            } footer: {
                                if isTipKariSuggestions {
                                    NavigationLink(destination: { NetworkSettingsView().navigationTitle("互联网") }, label: {
                                        Text("如不希望显示来自咔哩喵哩的推荐，可前往\(Text("设置").foregroundColor(Color.blue).bold())关闭")
                                    })
                                    .buttonStyle(.plain)
                                    .onDisappear {
                                        isTipKariSuggestions = false
                                    }
                                }
                            }
                        }
                        if videos.count != 0 {
                            Section {
                                ForEach(0..<videos.count, id: \.self) { i in
                                    #if os(watchOS)
                                    if isLargeSuggestionStyle {
                                        // 大图卡片：实体浅灰底由卡片自己画，List 行那层清掉
                                        // （行材质叠在大图上既发灰又最烧 GPU）；行内边距左右对称，卡片才能居中
                                        // WatchSuggestCard 自己持有这一条的 video 快照：画哪条就点开哪条，
                                        // 不再按下标在点击那一刻去数组里现取（推荐流整体替换时下标会漂）
                                        WatchSuggestCard(video: videos[i],
                                                         index: i,
                                                         isLarge: true,
                                                         isLastRow: i == videos.count - 1) { video in
                                            openVideo(video)
                                        } onLastRowAppear: {
                                            hasReachedFeedBottom = true
                                            LoadNewVideos()
                                        }
                                        // largeCardFullWidth：左右只留 2pt 细缝，黑边不再露出来
                                        .listRowInsets(EdgeInsets(top: 3, leading: 2, bottom: 3, trailing: 2))
                                        .listRowBackground(Color.clear)
                                        // largeModeLagFree：大图行不吃任何隐式动画，
                                        // 滚动时不再为行高/内容变化补间
                                        .transaction { $0.animation = nil }
                                    } else {
                                        WatchSuggestCard(video: videos[i],
                                                         index: i,
                                                         isLarge: false,
                                                         isLastRow: i == videos.count - 1) { video in
                                            openVideo(video)
                                        } onLastRowAppear: {
                                            hasReachedFeedBottom = true
                                            LoadNewVideos()
                                        }
                                    }
                                    #else
                                    if !isLargeSuggestionStyle {
                                        VideoCard(videos[i])
                                            .accessibilityIdentifier("SuggestedVideo\(i)")
                                            .onAppear {
                                                if i == videos.count - 1 {
                                                    hasReachedFeedBottom = true
                                                    LoadNewVideos()
                                                }
                                            }
                                    } else {
                                        LargeVideoCard(videos[i])
                                            .accessibilityIdentifier("SuggestedVideo\(i)")
                                            .onAppear {
                                                if i == videos.count - 1 {
                                                    hasReachedFeedBottom = true
                                                    LoadNewVideos()
                                                }
                                            }
                                    }
                                    #endif
                                }
                            }
                            Section {
                                if isLoadingNew || isFeedFetchingNew {
                                    ProgressView()
                                        .progressViewStyle(.circular)
                                        .centerAligned()
                                } else {
                                    Button {
                                        LoadNewVideosBySwipe()
                                    } label: {
                                        Label("上划刷新新视频", systemImage: "arrow.up.circle")
                                    }
                                }
                            }
                        } else if isFailedToLoad {
                            Button {
                                LoadNewVideos()
                            } label: {
                                Label("Home.more.error", systemImage: "wifi.exclamationmark")
                            }
                            Text("Home.no-internet")
                        } else {
                            // 刷新 / 首次加载期间：列表里保留一张空白卡片，卡片中央是系统六点加载动画
                            Section {
                                ProgressView()
                                    .progressViewStyle(.circular)
                                    .centerAligned()
                            }
                        }
                    }
                    .scrollIndicators(.never)
                    // coldStartFeedTop：冷启动时列表会被复原到上次的滚动位置，
                    // 「推荐」大字于是被顶成小字、首卡还被切掉一截（实拍对照过）。
                    // 每次进程启动换个新身份，系统没有旧身份可复原，第一帧就停在最顶上
                    .id(launchFeedIdentity)
                    .defaultScrollAnchor(.top)
                    .modifier(LargeFeedZeroSideMarginsWhenLarge(isLarge: isLargeSuggestionStyle))
                    .pushingVideoDestination($pushingVideo)
                    .onChange(of: pushingVideo) {
                        saveLastWatchPage(pushingVideo)
                    }
                    // 列表身份每进程换新（.id(launchFeedIdentity)）+ 锚定顶部，
                    // 系统没有旧滚动位置可复原，第一帧就是「推荐」大字 + 完整首卡（图二）
                }
                if debugBuild {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            Text("咔哩喵哩\n调试构建。 Build \(Bundle.main.infoDictionary?["CFBundleVersion"] as! String).xc_verd.\(Text({ () -> String in let df = DateFormatter(); df.dateFormat = "yyMMdd-hhmm"; return df.string(from: Date(timeIntervalSince1970: TimeInterval(CodingTime.getCodingTimestamp()))) }()))")
                                .font(.system(size: 7))
                                .multilineTextAlignment(.trailing)
                            Spacer()
                                .frame(width: 10)
                        }
                        Spacer()
                            .frame(height: 10)
                    }
                    .allowsHitTesting(false)
                    .ignoresSafeArea()
                }
            }
            // 推荐页自己的标题：整根导航栏是共用的，本页也要写 title，
            // 显示模式 large，进 App 就直接是「推荐」大字，而不是收在中间的小字
            .navigationTitle("Home")
            .navigationBarTitleDisplayMode(.large)
            .onAppear {
                LoadKariSuggestions()
                if !isFirstLoaded {
                    // 上次的视频页已由 pushingVideo 的第一帧初值恢复，这里不再延迟补推
                    if pushingVideo == nil, let lastPage = loadLastWatchPage() {
                        pushingVideo = lastPage
                    }
                    // 快照里的视频也算看过，紧接着拉的新一批不会把它们再推一遍
                    if seenBvids.isEmpty && !videos.isEmpty {
                        for item in videos {
                            if let bv = item["BV"] { seenBvids.insert(bv) }
                        }
                    }
                    LoadNewVideos()
                    #if os(watchOS)
                    Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
                        isShowingAudioController = pIsAudioControllerAvailable
                    }
                    #endif
                    isFirstLoaded = true
                }
                #if !os(watchOS)
                kariRequestAPI("/bili/notice") { respStr, isSuccess in
                    if isSuccess {
                        notice = respStr.apiFixed()
                    }
                }
                #endif
                kariRequestAPI("/bili/newver") { respStr, isSuccess in
                    if isSuccess {
                        let rawVersion = respStr.apiFixed()
                        let versionPart: String
                        if let pipeIndex = rawVersion.firstIndex(of: "|") {
                            versionPart = String(rawVersion[..<pipeIndex])
                        } else {
                            versionPart = rawVersion
                        }
                        let spdVer = versionPart.split(separator: ".")
                        if 3...4 ~= spdVer.count {
                            newMajorVer = versionPart
                            if let x = Int(spdVer[0]), let y = Int(spdVer[1]), let z = Int(spdVer[2]) {
                                var currentVersion = ""
                                if let _url = Bundle.main.url(forResource: "SemanticVersion", withExtension: "drkdatas"),
                                   let _semVer = try? String(contentsOf: _url) {
                                    let semVer = _semVer.trimmingCharacters(in: .whitespacesAndNewlines)
                                    if semVer != "Unknown" {
                                        currentVersion = semVer
                                    }
                                }
                                if currentVersion.isEmpty {
                                    currentVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
                                }
                                let currVerSpd = currentVersion.split(separator: ".")
                                if 3...4 ~= currVerSpd.count,
                                   let cx = Int(currVerSpd[0]), let cy = Int(currVerSpd[1]), let cz = Int(currVerSpd[2]) {
                                    if x > cx {
                                        isNewVerAvailable = true
                                    } else if x == cx && y > cy {
                                        isNewVerAvailable = true
                                    } else if x == cx && y == cy && z > cz {
                                        isNewVerAvailable = true
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .sheet(isPresented: $isNetworkFixPresented, content: { NetworkFixView() })
        }
        
        /// 点卡片打开视频：推的必须是这一帧画在卡片上的那条视频。
        /// 同一条再点一次时先把 item 清空，否则 pushingVideo 没变化、导航不会响应。
        func openVideo(_ video: [String: String]) {
            if pushingVideo?["BV"] == video["BV"] {
                pushingVideo = nil
                DispatchQueue.main.async {
                    pushingVideo = video
                }
            } else {
                pushingVideo = video
            }
        }
        func LoadNewVideos() {
            if seenBvids.isEmpty && !persistedShownBvids.isEmpty {
                seenBvids.formUnion(persistedShownBvids)
                showedAvidList += persistedShownBvids.compactMap { bv2av(bvid: $0) }
            }
            guard !isFeedFetchingNew else { return }
            // 从控制中心 / 后台回来时整表会重新布局，最后一行会再响一次 onAppear：
            // 以前立刻又拉一批，底部冒小菊花、封面灰一下，看着像整页重新加载。
            // 真滑到底续拉不受影响（那时距上次拉取早就超过 3 秒）
            if Date.now.timeIntervalSince(lastFeedLoadAt) < 3 { return }
            lastFeedLoadAt = Date.now
            isFeedFetchingNew = true
            isLoadingNew = true
            isFailedToLoad = false
            let headers: HTTPHeaders = [
                // 带上设备标识与登录态：服务端才会按这个账号 + 这台设备的浏览口味推
                "cookie": "SESSDATA=\(sessdata); buvid3=\(globalBuvid3); buvid4=\(globalBuvid4)",
                "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
            ]
            LoadRecommendBatch(headers: headers, seen: seenBvids, attempt: 0, collected: [[String: String]]())
        }
        func LoadRecommendBatch(headers: HTTPHeaders, seen: Set<String>, attempt: Int, collected: [[String: String]]) {
            // seo_info 必须是完整 JSON，服务端才会按 last_showlist 排除已推过的视频
            var lastShowlist = ""
            for avid in showedAvidList.suffix(60) {
                if lastShowlist != "" { lastShowlist += "," }
                lastShowlist += "\"av\(avid)\""
            }
            let seoInfo = "{\"last_showlist\":[\(lastShowlist)]}"
            // brush 每次随机：固定值会让服务端一直按「已经刷了 4 页」的上下文给相似结果
            let paramEncoded = "y_num=5&fresh_type=3&feed_version=V_FAVOR_WATCH_LATER&fresh_idx_1h=\(freshCount)&fetch_row=1&fresh_idx=\(freshCount)&brush=\(Int.random(in: 0...9))&homepage_ver=1&ps=20&last_y_num=5&screen=2353-686&web_location=1430654&seo_info=\(seoInfo)"
            biliWbiSign(paramEncoded: paramEncoded.base64Encoded()) { signed in
                guard let signed else {
                    FinishRecommendBatch(collected: collected, failed: collected.isEmpty)
                    return
                }
                requestJSON("https://api.bilibili.com/x/web-interface/wbi/index/top/feed/rcmd?\(signed)", headers: headers) { respJson, isSuccess in
                    var newItems = collected
                    if isSuccess && CheckBApiError(from: respJson, noTip: true) {
                        for videoInfo in respJson["data"]["item"] {
                            // 广告位没有 bvid，跳过；已出现过的也跳过
                            let bvid = videoInfo.1["bvid"].string ?? ""
                            if bvid == "" { continue }
                            if seen.contains(bvid) { continue }
                            if newItems.contains(where: { $0["BV"] == bvid }) { continue }
                            newItems.append(["Pic": videoInfo.1["pic"].string ?? "E",
                                             "Title": videoInfo.1["title"].string ?? "[加载失败]",
                                             "BV": bvid,
                                             "UP": videoInfo.1["owner"]["name"].string ?? "[加载失败]",
                                             "View": String(videoInfo.1["stat"]["view"].int ?? -1),
                                             "Danmaku": String(videoInfo.1["stat"]["danmaku"].int ?? -1)])
                            if newItems.count >= 20 { break }
                        }
                        // 这一批被去重得差不多时，换个 fresh_idx 再要一批，凑够一屏
                        if newItems.count < 20 && attempt < 2 {
                            DispatchQueue.main.async { freshCount += 1 }
                            LoadRecommendBatch(headers: headers, seen: seen, attempt: attempt + 1, collected: newItems)
                            return
                        }
                        FinishRecommendBatch(collected: newItems, failed: false)
                    } else {
                        FinishRecommendBatch(collected: newItems, failed: newItems.isEmpty)
                    }
                }
            }
        }
        func FinishRecommendBatch(collected: [[String: String]], failed: Bool) {
            DispatchQueue.main.async {
                if !collected.isEmpty {
                    // 上划加载：追加在后面
                    videos.append(contentsOf: collected)
                    for item in collected {
                        if let bv = item["BV"] {
                            seenBvids.insert(bv)
                            showedAvidList.append(bv2av(bvid: bv))
                        }
                    }
                    if showedAvidList.count > 300 {
                        showedAvidList = Array(showedAvidList.suffix(300))
                    }
                    // 记到本地：下次冷启动不再把同一批推一遍
                    let newBvids = collected.compactMap { $0["BV"] }
                    persistedShownBvids = Array((persistedShownBvids + newBvids).suffix(120))
                    UserDefaults.standard.set(persistedShownBvids, forKey: "RecommendShownBvids")
                }
                // 快照落盘：下次被系统重建时先用它把内容画出来
                if !videos.isEmpty {
                    saveRecommendFeedSnapshot(videos)
                }
                isLoadingNew = false
                isFeedFetchingNew = false
                if failed {
                    isFailedToLoad = videos.isEmpty
                    if isShowNetworkFixing {
                        isNetworkFixPresented = true
                    }
                } else {
                    hasReachedFeedBottom = false
                    freshCount += 1
                }
            }
        }
        func LoadNewVideosBySwipe() {
            // 只在已经滑到列表底部时响应，避免正常滑动时误触发
            guard hasReachedFeedBottom else { return }
            guard Date().timeIntervalSince(lastSwipeLoadTime) > 1.2 else { return }
            lastSwipeLoadTime = Date()
            LoadNewVideos()
        }
        func LoadKariSuggestions() {
            kariRequestAPI("/bili/sgsfrmdrk") { respStr, isSuccess in
                if isSuccess {
                    if !respStr.apiFixed().hasPrefix("BV") { return }
                    let bvs = respStr.apiFixed().split(separator: "|").map { String($0) }
                    let headers: HTTPHeaders = [
                        "cookie": "SESSDATA=\(sessdata); buvid3=\(globalBuvid3); buvid4=\(globalBuvid4)",
                        "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
                    ]
                    var suggestions = [[String: String]]()
                    Task {
                        for bvid in bvs {
                            let result = await requestJSON("https://api.bilibili.com/x/web-interface/view?bvid=\(bvid)", headers: headers)
                            if case let .success(respJson) = result {
                                if !CheckBApiError(from: respJson) { return }
                                var vd = ["BV": bvid]
                                vd.updateValue(respJson["data"]["title"].string ?? "[加载失败]", forKey: "Title")
                                vd.updateValue(String(respJson["data"]["stat"]["view"].int ?? 0), forKey: "View")
                                vd.updateValue(String(respJson["data"]["stat"]["danmaku"].int ?? 0), forKey: "Danmaku")
                                vd.updateValue(respJson["data"]["pic"].string ?? "[加载失败]", forKey: "Pic")
                                vd.updateValue(respJson["data"]["owner"]["name"].string ?? "[加载失败]", forKey: "UP")
                                suggestions.append(vd)
                            }
                        }
                        kariSuggestions = suggestions
                    }
                }
            }
        }
        
        @ViewBuilder
        func LargeFixedForm(@ViewBuilder _ content: () -> some View) -> some View {
            #if os(watchOS)
            if isLargeSuggestionStyle {
                // largeModeLagFree：原来这里给 List 外面又套了一层 Form，
                // 两个滚动容器嵌套，每帧两遍布局 + 手势仲裁，是大图卡顿的主因。
                // 大图行是自绘实底卡片，用不到 Form 的行材质，直接让 List 自己滚
                content()
                    .scrollIndicators(.never)
            } else {
                content()
            }
            #else
            content()
            #endif
        }
    }
    
    enum FestivalType {
        case normal
        case fools
        case newyr
        case birthday
    }
}

extension View {
    /// 程序化推到视频详情页（watchOS 10 / iOS 17 起才有 navigationDestination(item:)）
    @ViewBuilder
    func pushingVideoDestination(_ binding: Binding<[String: String]?>) -> some View {
        if #available(iOS 17.0, watchOS 10.0, *) {
            self.navigationDestination(item: binding) { video in
                VideoDetailView(videoDetails: video)
                    // 每个视频一份独立身份：详情页的 videoDetails 是 @State（只在 init 里赋一次），
                    // 复用同一个视图实例会继续显示上一条视频，正好就是「点 A 进了不相关的 B」
                    .id(video["BV"] ?? video["Title"] ?? "video-detail")
            }
        } else {
            self
        }
    }
}

/// coldStartFeedTop：推荐流列表的启动身份。每次进程启动换一个，
/// 这样系统不会把上次的滚动位置复原回来（冷启动第一帧恒在顶部）
private let launchFeedIdentity = UUID().uuidString

// MARK: - 页面状态快照（App 被系统停掉重建时把上一次的内容放回去）

/// 内存里带一份缓存：videos 的初始值每次 init 都会求值，不能每次去解一遍 JSON
private var recommendFeedSnapshotCache: [[String: String]]?

/// 推荐流快照：最多 30 条，重建/冷启动时第一帧直接画出来，不闪空白加载卡
func saveRecommendFeedSnapshot(_ items: [[String: String]]) {
    let trimmed = Array(items.suffix(30))
    recommendFeedSnapshotCache = trimmed
    guard let data = try? JSONEncoder().encode(trimmed) else { return }
    UserDefaults.standard.set(data, forKey: "RecommendFeedSnapshot")
}

func loadRecommendFeedSnapshot() -> [[String: String]] {
    if let cached = recommendFeedSnapshotCache { return cached }
    guard let data = UserDefaults.standard.data(forKey: "RecommendFeedSnapshot"),
          let items = try? JSONDecoder().decode([[String: String]].self, from: data) else {
        recommendFeedSnapshotCache = []
        return []
    }
    recommendFeedSnapshotCache = items
    return items
}

/// 刚才打开的视频页：只在当前进程内保留 2 分钟，用于后台/控制中心重建时恢复；
/// 从后台划掉 App 后重新打开是全新进程，这里为空，冷启动就会落在推荐页。
private var lastWatchPageCache: (video: [String: String], at: Date)?

func saveLastWatchPage(_ video: [String: String]?) {
    guard let video else {
        lastWatchPageCache = nil
        return
    }
    lastWatchPageCache = (video, Date.now)
}

func loadLastWatchPage() -> [String: String]? {
    guard let cache = lastWatchPageCache,
          Date.now.timeIntervalSince(cache.at) < 120 else { return nil }
    return cache.video
}

#if os(watchOS)
/// 推荐流卡片（watchOS）：视频信息由视图自己持有，Button 的 action 直接用这份快照。
/// 以前是在 action 里 `videos[i]` 现取 —— 推荐流整体替换/追加后下标会漂到别的视频上，
/// 表现就是「点这张卡，进到完全不相关的视频」。
struct WatchSuggestCard: View {
    let video: [String: String]
    let index: Int
    let isLarge: Bool
    let isLastRow: Bool
    var onTap: ([String: String]) -> Void
    var onLastRowAppear: () -> Void

    var body: some View {
        VideoCardButton(video, large: isLarge) {
            onTap(video)
        }
        .accessibilityIdentifier("SuggestedVideo\(index)")
        .onAppear {
            if isLastRow {
                onLastRowAppear()
            }
        }
    }
}
#endif

/// largeCardFullWidth：把滚动容器自带的左右内容边距清零（watchOS 10 / iOS 17 起）。
private struct LargeFeedZeroSideMargins: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17.0, watchOS 10.0, *) {
            content.contentMargins(.horizontal, 0, for: .scrollContent)
        } else {
            content
        }
    }
}

/// 只有大图视图时才清左右边距：小图列表的留白保持原样。
private struct LargeFeedZeroSideMarginsWhenLarge: ViewModifier {
    var isLarge: Bool

    func body(content: Content) -> some View {
        if isLarge {
            content.modifier(LargeFeedZeroSideMargins())
        } else {
            content
        }
    }
}
