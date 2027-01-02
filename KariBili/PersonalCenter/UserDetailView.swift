//
//
//  UserDetailView.swift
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
import DarockUI
import Alamofire
import SwiftyJSON
import DarockFoundation
import AuthenticationServices
import SDWebImageSwiftUI

/// 视频列表整页大小：动态接口一次只给 20 条，
/// 手表一屏也就三五条，ps=50 等于白白多解析 2.5 倍 JSON、多下 2.5 倍封面
private let kariSpaceVideoPageSize = 20

/// 视频列表首屏缓存（按 mid 存一周）：重进 UP 主页先把上次内容秒开，再静默刷新
private func kariSpaceVideoCacheRead(uid: String) -> [[String: String]]? {
    guard !uid.isEmpty,
          let data = UserDefaults.standard.data(forKey: "KariSpaceVideoCache_\(uid)"),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let ts = obj["t"] as? Double,
          Date().timeIntervalSince1970 - ts < 60 * 60 * 24 * 7,
          let raw = obj["v"] as? [[String: Any]] else {
        return nil
    }
    var result = [[String: String]]()
    for item in raw {
        var row = [String: String]()
        for (key, value) in item {
            row[key] = value as? String ?? ""
        }
        result.append(row)
    }
    return result.isEmpty ? nil : result
}

private func kariSpaceVideoCacheWrite(uid: String, videos: [[String: String]]) {
    guard !uid.isEmpty, !videos.isEmpty else { return }
    let payload: [String: Any] = ["t": Date().timeIntervalSince1970, "v": videos]
    if let data = try? JSONSerialization.data(withJSONObject: payload) {
        UserDefaults.standard.set(data, forKey: "KariSpaceVideoCache_\(uid)")
    }
}


struct UserDetailView: View {
    var uid: String
    /// 从评论区进来时带上的属地（账号级属地上游不一定下发，这条一定准）
    var ipLocationHint: String = ""
    @AppStorage("DedeUserID") private var dedeUserID = ""
    @AppStorage("DedeUserID__ckMd5") private var dedeUserID__ckMd5 = ""
    @AppStorage("SESSDATA") private var sessdata = ""
    @AppStorage("bili_jct") private var biliJct = ""
    @AppStorage("CachedBiliTicket") private var cachedBiliTicket = ""
    @State private var userFaceUrl = ""
    @State private var userFaceAvgColor = ""
    @State private var backgroundPicOpacity = 0.0
    @State private var username = ""
    @State private var userLevel = 0
    @State private var officialType = -1
    @State private var officialTitle = ""
    @State private var userSign = ""
    @State private var followCount = -1
    @State private var fansCount = -1
    @State private var vipLabel = ""
    @State private var videos = [[String: String]]()
    @State private var viewSelector: UserDetailViewPubsType = .video
    @State private var articles = [[String: String]]()
    @State private var videoCount = 0
    @State private var articalCount = 0
    @State private var coinCount = -1
    @State private var isFollowed = false
    @State private var isInfoSheetPresented = false
    @State private var currentExp = 0
    @State private var nextExp = 0
    @State private var minExp = 0
    @State private var ipLocation = ""
    /// 硬核会员（Lv6 徽章带⚡）
    @State private var isSeniorMember = false
#if os(watchOS)
    @State private var isSendbMessagePresented = false
    #endif
    /// 硬核会员标记：acc/info 有时不带这个字段，用名片接口补一次（该接口无需 wbi 签名）
    private func fetchSeniorMemberFlag() {
        let headers: HTTPHeaders = [
            "cookie": "SESSDATA=\(sessdata);",
            "referer": "https://www.bilibili.com/",
            "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
        ]
        requestJSON("https://api.bilibili.com/x/web-interface/card?mid=\(uid)&photo=false", headers: headers) { respJson, isSuccess in
            guard isSuccess else { return }
            let card = respJson["data"]["card"]
            isSeniorMember = (card["is_senior_member"].int ?? 0) == 1
            if userLevel == 0 {
                userLevel = card["level_info"]["current_level"].int ?? 0
            }
        }
    }
    /// 等级经验兜底：acc/info 偶尔不带经验（或签名/风控返回失败），改从名片接口再取一次
    private func fetchLevelExpFallback() {
        let headers: HTTPHeaders = [
            "cookie": "SESSDATA=\(sessdata);",
            "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
        ]
        requestJSON("https://api.bilibili.com/x/web-interface/card?mid=\(uid)&photo=false", headers: headers) { respJson, isSuccess in
            guard isSuccess else { return }
            let levelInfo = respJson["data"]["card"]["level_info"]
            let next = levelInfo["next_exp"].int ?? Int(levelInfo["next_exp"].string ?? "") ?? 0
            if next > 0 {
                currentExp = levelInfo["current_exp"].int ?? 0
                nextExp = next
            }
        }
    }
    let levelColors = [Color(red: 192/255, green: 192/255, blue: 192/255), //0
                       Color(red: 192/255, green: 192/255, blue: 192/255), //1
                       Color(red: 155/255, green: 208/255, blue: 160/255), //2
                       Color(red: 142/255, green: 203/255, blue: 235/255), //3
                       Color(red: 244/255, green: 190/255, blue: 146/255), //4
                       Color(red: 222/255, green: 111/255, blue: 60/255), //5
                       Color(red: 234/255, green: 51/255, blue: 35/255)]  //6
    var levelColor: Color {
        levelColors[Swift.min(Swift.max(userLevel, 0), 6)]
    }
    var levelPrevColor: Color {
        levelColors[Swift.min(Swift.max(userLevel - 1, 0), 6)]
    }
    var body: some View {
        Group {
            #if !os(watchOS)
            TabView {
                ScrollView {
                    VStack {
                        Spacer()
                            .frame(height: 20)
                        HStack {
                            Spacer()
                            WebImage(url: URL(string: userFaceUrl))
                                .resizable()
                                .placeholder {
                                    Circle()
                                        .redacted(reason: .placeholder)
                                }
                                .clipShape(Circle())
                                .frame(width: 150, height: 150)
                            Spacer()
                        }
                        HStack {
                            Spacer()
                            VStack {
                                if followCount != -1 {
                                    Text(String(followCount))
                                        .font(.system(size: 18))
                                } else {
                                    Text("114")
                                        .font(.system(size: 18))
                                        .redacted(reason: .placeholder)
                                }
                                Text("Account.subscribed")
                                    .font(.system(size: 16))
                                    .opacity(0.6)
                                    .lineLimit(1)
                            }
                            Spacer()
                            VStack {
                                if fansCount != -1 {
                                    Text(String(fansCount).shorter())
                                        .font(.system(size: 18))
                                } else {
                                    Text("114")
                                        .font(.system(size: 18))
                                        .redacted(reason: .placeholder)
                                }
                                Text("Account.followers")
                                    .font(.system(size: 16))
                                    .opacity(0.6)
                                    .lineLimit(1)
                            }
                            Spacer()
                        }
                        if dedeUserID == uid {
                            HStack {
                                Text("")
                                    .font(.custom("bilibili", size: 20))
                                    .opacity(0.55)
                                    .offset(y: 1)
                                Text(String(coinCount))
                                    .font(.system(size: 20))
                            }
                        }
                        HStack {
                            if dedeUserID != uid {
                                Button(action: {
                                    let headers: HTTPHeaders = [
                                        "cookie": "SESSDATA=\(sessdata);",
                                        "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
                                    ]
                                    AF.request("https://api.bilibili.com/x/relation/modify", method: .post, parameters: ModifyUserRelation(fid: Int64(uid)!, act: isFollowed ? 2 : 1, csrf: biliJct), headers: headers).response { response in
                                        let json = try! JSON(data: response.data!)
                                        let code = json["code"].int!
                                        if code == 0 {
                                            tipWithText(isFollowed ? String(localized: "Account.tips.unfollowed") : String(localized: "Account.tips.followed"), symbol: "checkmark.circle.fill")
                                            isFollowed.toggle()
                                        } else {
                                            tipWithText(json["message"].string!, symbol: "checkmark.circle.fill")
                                        }
                                    }
                                }, label: {
                                    HStack {
                                        Image(systemName: isFollowed ? "person.badge.minus" : "person.badge.plus")
                                        Text(isFollowed ? String(localized: "Account.unfollow") : String(localized: "Account.follow"))
                                    }
                                })
                                .buttonStyle(.borderedProminent)
                            }
                            NavigationLink(destination: { bMessageSendView(uid: Int64(uid)!, username: username) }, label: {
                                HStack {
                                    Image(systemName: "ellipsis.bubble")
                                    Text("Account.direct-message")
                                }
                            })
                            .buttonStyle(.borderedProminent)
                        }
                        if uid == dedeUserID {
                            if userLevel > 0 && nextExp > 0 {
                                Gauge(value: Double(currentExp), in: Double(min(minExp, nextExp))...Double(max(minExp, nextExp)), label: {
                                    Text("经验")
                                }, currentValueLabel: {
                                    Text(String(currentExp))
                                }, minimumValueLabel: {
                                    Text(String(minExp))
                                }, maximumValueLabel: {
                                    Text(String(nextExp))
                                })
                                .gaugeStyle(.accessoryLinear)
                                .tint(Gradient(colors: [levelPrevColor, levelColor]))
                            }
                        }
                        HStack {
                            Image(systemName: "person.text.rectangle")
                                .foregroundColor(.secondary)
                                .frame(width: 20, height: 20)
                            Text(uid)
                                .font(.system(size: 15))
                            Spacer()
                        }
                        if officialType != -1 {
                            HStack {
                                Image(systemName: "bolt.circle")
                                    .foregroundColor(officialType == 0 ? Color(hex: 0xFDD663) : Color(hex: 0xA0C0F4))
                                    .frame(width: 20, height: 20)
                                Text("\(Text(String(localized: "Account.certification")).bold())\n\(officialTitle)")
                                    .font(.system(size: 15))
                                Spacer()
                            }
                        }
                        if !vipLabel.isEmpty {
                            HStack {
                                WebImage(url: URL(string: "https://s1.hdslb.com/bfs/seed/jinkela/short/user-avatar/big-vip.svg"))
                                    .resizable()
                                    .frame(width: 20, height: 20)
                                Text(vipLabel)
                                    .font(.system(size: 15))
                                    .bold()
                                Spacer()
                            }
                        }
                        HStack {
                            Image(systemName: "graduationcap.circle")
                                .foregroundColor(levelColor)
                                .frame(width: 20, height: 20)
                            Text("Lv\(userLevel)")
                                .font(.system(size: 15))
                                .bold()
                            Spacer()
                        }
                        HStack {
                            Image(systemName: "info.circle")
                                .foregroundColor(.secondary)
                                .frame(width: 20, height: 20)
                            Text(userSign)
                                .font(.system(size: 14))
                                .foregroundColor(.secondary)
                            Spacer()
                        }
                    }
                    .padding()
                }
                .tag(1)
                .tabItem {
                    Label("详情", systemImage: "ellipsis")
                }
                UserDynamicListView(uid: uid)
                    .tag(2)
                    .tabItem {
                        Label("动态", systemImage: "rectangle.stack.fill")
                    }
                VideosListBase(uid: uid, username: $username, videos: $videos, articles: $articles, viewSelector: $viewSelector, videoCount: $videoCount, articalCount: $articalCount)
                    .tag(3)
                    .navigationTitle(viewSelector == .video ? "Account.videos.\(videoCount)" : "Account.articals.\(articalCount)")
                    .tabItem {
                        Label("稿件", systemImage: "doc.on.doc.fill")
                    }
            }
            #else
            TabView {
                FirstPageBase(uid: uid, userFaceUrl: $userFaceUrl, username: $username, followCount: $followCount, fansCount: $fansCount, coinCount: $coinCount, isFollowed: $isFollowed, isSendbMessagePresented: $isSendbMessagePresented, userSign: $userSign, userLevel: $userLevel, currentExp: $currentExp, nextExp: $nextExp, ipLocation: $ipLocation, isSeniorMember: isSeniorMember)
                    .navigationDestination(isPresented: $isSendbMessagePresented, destination: { bMessageSendView(uid: Int64(uid)!, username: username) })
                    .toolbar {
                        ToolbarItemGroup(placement: .bottomBar) {
                            Button(action: {
                                let headers: HTTPHeaders = [
                                    "cookie": "SESSDATA=\(sessdata);"
                                ]
                                AF.request("https://api.bilibili.com/x/relation/modify", method: .post, parameters: ModifyUserRelation(fid: Int64(uid)!, act: isFollowed ? 2 : 1, csrf: biliJct), headers: headers).response { response in
                                    let json = try! JSON(data: response.data!)
                                    let code = json["code"].int!
                                    if code == 0 {
                                        tipWithText(isFollowed ? String(localized: "Account.tips.unfollowed") : String(localized: "Account.tips.followed"), symbol: "checkmark.circle.fill")
                                        isFollowed.toggle()
                                    } else {
                                        tipWithText(json["message"].string!, symbol: "xmark.circle.fill")
                                    }
                                }
                            }, label: {
                                Image(systemName: isFollowed ? "person.badge.minus" : "person.badge.plus")
                            })
                            VStack {
                                if dedeUserID == uid {
                                    HStack {
                                        Image(systemName: "b.circle")
                                            .font(.system(size: 12))
                                            .opacity(0.55)
                                            .offset(y: 1)
                                        if coinCount != -1 {
                                            Text(String(coinCount))
                                                .font(.system(size: 14))
                                        } else {
                                            Text("114")
                                                .font(.system(size: 14))
                                                .redacted(reason: .placeholder)
                                        }
                                    }
                                }
                                Button(action: {
                                    isInfoSheetPresented = true
                                }, label: {
                                    Text(officialType == -1 ? "Account.info" : "Account.certification")
                                })
                                .buttonStyle(.borderless)
                                .font(.caption)
                            }
                            Button(action: {
                                isSendbMessagePresented = true
                            }, label: {
                                Image(systemName: "ellipsis.bubble")
                            })
                        }
                    }
                    .navigationTitle("")
                    .sheet(isPresented: $isInfoSheetPresented, content: {
                        ScrollView {
                            SecondPageBase(uid: uid, officialType: $officialType, officialTitle: $officialTitle, userSign: $userSign, userLevel: $userLevel, vipLabel: $vipLabel)
                        }
                    })
                    .tag(1)
                VideosListBase(uid: uid, backgroundHex: userFaceAvgColor, username: $username, videos: $videos, articles: $articles, viewSelector: $viewSelector, videoCount: $videoCount, articalCount: $articalCount)
                    .tag(2)
                    .navigationTitle(viewSelector == .video ? "Account.videos.\(videoCount)" : "Account.articals.\(articalCount)")
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(action: {
                                // 换容器（List ↔ ScrollView）时不要动画，否则会留下半帧黑快照
                                var transaction = Transaction()
                                transaction.disablesAnimations = true
                                withTransaction(transaction) {
                                    if viewSelector == .video {
                                        viewSelector = .article
                                    } else if viewSelector == .article {
                                        viewSelector = .dynamic
                                    } else if viewSelector == .dynamic {
                                        viewSelector = .video
                                    }
                                }
                            }, label: {
                                Image(systemName: viewSelector == .video ? "play.circle" : viewSelector == .article ? "doc.text.image" : "doc.richtext")
                            })
                        }
                    }
            }
            .tabViewStyle(.verticalPage)
            .containerBackground(userFaceAvgColor.isEmpty ? Color.accentColor.gradient : {
                let hexSanitized = userFaceAvgColor.hasPrefix("#") ? String(userFaceAvgColor.dropFirst()) : userFaceAvgColor
                guard hexSanitized.count == 6, let intValue = Int(hexSanitized, radix: 16) else {
                    return Color.accentColor.gradient
                }
                let red = Double((intValue >> 16) & 0xFF) / 255.0
                let green = Double((intValue >> 8) & 0xFF) / 255.0
                let blue = Double(intValue & 0xFF) / 255.0
                return Color(red: red, green: green, blue: blue).gradient
            }(), for: .navigation)
            #endif
        }
        .onAppear {
            if ipLocation.isEmpty && !ipLocationHint.isEmpty {
                ipLocation = ipLocationHint
            }
            // 资料接口不下发属地：退一步用评论区缓存过的（这个人在评论里显示过属地）
            if ipLocation.isEmpty,
               let cached = (UserDefaults.standard.dictionary(forKey: "IPLocationCache") as? [String: String])?[uid],
               !cached.isEmpty {
                ipLocation = cached
            }
            fetchSeniorMemberFlag()
            Task {
                // wbi 签名接口偶发失败会直接返回 nil，重试两次再放弃，避免等级/经验一直停在初始值
                var infoRetry = 0
                var info = await BiliAPI.shared.userInfo(of: uid)
                while info == nil && infoRetry < 2 {
                    infoRetry += 1
                    try? await Task.sleep(nanoseconds: 2 * 1_000_000_000)
                    info = await BiliAPI.shared.userInfo(of: uid)
                }
                if let info = info {
                    userFaceUrl = info.face
                    username = info.name
                    userLevel = info.level
                    isSeniorMember = info.isSeniorMember
                    officialType = info.official.type
                    officialTitle = info.official.title
                    userSign = info.sign
                    coinCount = Int(info.coins)
                    vipLabel = info.vip?.label.text ?? ""
                    if info.levelNextExp > 0 {
                        currentExp = info.levelCurrentExp
                        nextExp = info.levelNextExp
                    } else if userLevel < 6 {
                        fetchLevelExpFallback()
                    }
                    if !info.ipLocation.isEmpty { ipLocation = info.ipLocation }
                    if let relation = await BiliAPI.shared.userRelation(of: uid) {
                        followCount = relation.following
                        fansCount = relation.follower
                    }
                    requestJSON("\(userFaceUrl)@.avg_color") { respJson, isSuccess in
                        if isSuccess {
                            withAnimation(.easeOut) {
                                userFaceAvgColor = respJson["RGB"].string ?? ""
                            }
                        }
                    }
                }
            }
            Task {
                isFollowed = await BiliAPI.shared.isFollowed(user: uid)
            }
            if uid == dedeUserID {
                Task {
                    if let exp = await BiliAPI.shared.currentUserExperience() {
                        if exp.next > 0 {
                            currentExp = exp.current
                            nextExp = exp.next
                            minExp = exp.min
                        }
                    }
                }
            }
        }
        .task {
            // 简介 / 等级 / 经验 / 粉丝数每 30 秒刷新一次，避免进页面后数据一直停在旧值
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30 * 1_000_000_000)
                guard !Task.isCancelled else { break }
                if let info = await BiliAPI.shared.userInfo(of: uid) {
                    userSign = info.sign
                    userLevel = info.level
                    isSeniorMember = info.isSeniorMember
                    if info.levelNextExp > 0 {
                        currentExp = info.levelCurrentExp
                        nextExp = info.levelNextExp
                    } else if userLevel < 6 {
                        fetchLevelExpFallback()
                    }
                    if !info.ipLocation.isEmpty { ipLocation = info.ipLocation }
                }
                if let relation = await BiliAPI.shared.userRelation(of: uid) {
                    followCount = relation.following
                    fansCount = relation.follower
                }
            }
        }
    }
    
    #if !os(watchOS)
    struct VideosListBase: View {
        var uid: String
        @Binding var username: String
        @Binding var videos: [[String: String]]
        @Binding var articles: [[String: String]]
        @Binding var viewSelector: UserDetailViewPubsType
        @Binding var videoCount: Int
        @Binding var articalCount: Int
        @AppStorage("DedeUserID") private var dedeUserID = ""
        @AppStorage("DedeUserID__ckMd5") private var dedeUserID__ckMd5 = ""
        @AppStorage("SESSDATA") private var sessdata = ""
        @AppStorage("bili_jct") private var biliJct = ""
        @State private var isNoVideo = false
        @State private var isNoArticle = false
        @State private var isVideosLoaded = false
        @State private var isArticlesLoaded = false
        @State private var videoTotalPage = 1
        @State private var videoNowPage = 1
        @State private var articleTotalPage = 1
        @State private var articleNowPage = 1
        @State private var isVideoPageJumpPresented = false
        @State private var videoTargetJumpPageCache = ""
        @State private var isArticalPageJumpPresented = false
        @State private var articleTargetJumpPageCache = ""
        var body: some View {
            List {
                Section {
                    Button(action: {
                        if viewSelector == .video {
                            viewSelector = .article
                            RefreshArticles()
                        } else if viewSelector == .article {
                            articles.removeAll()
                            viewSelector = .video
                        }
                    }, label: {
                        HStack {
                            Image(systemName: viewSelector == .video ? "play.circle" : "doc.text.image")
                            Text(viewSelector == .video ? String(localized: "Account.check-videos") : String(localized: "Account.check-articles"))
                        }
                    })
                }
                if viewSelector == .video {
                    if videos.count != 0 {
                        Section {
                            ForEach(0...videos.count - 1, id: \.self) { i in
                                VideoCard(["Pic": videos[i]["PicUrl"]!, "Title": videos[i]["Title"]!, "BV": videos[i]["BV"]!, "UP": username, "View": videos[i]["PlayCount"]!, "Danmaku": videos[i]["DanmakuCount"]!])
                            }
                        }
                        Section {
                            if videoNowPage != 1 {
                                Button(action: {
                                    videoNowPage -= 1
                                    RefreshVideos()
                                }, label: {
                                    Text("Account.list.last-page")
                                        .bold()
                                })
                            }
                            Text("\(videoNowPage) / \(videoTotalPage)")
                                .font(.system(size: 18, weight: .bold))
                                .sheet(isPresented: $isVideoPageJumpPresented, content: {
                                    VStack {
                                        Text("Account.list.goto")
                                            .font(.system(size: 20, weight: .bold))
                                        HStack {
                                            TextField("Account.list.destination", text: $videoTargetJumpPageCache) {
                                                if let cInt = Int(videoTargetJumpPageCache) {
                                                    if cInt <= 0 {
                                                        videoTargetJumpPageCache = "1"
                                                    }
                                                    if cInt > videoTotalPage {
                                                        videoTargetJumpPageCache = String(videoTotalPage)
                                                    }
                                                } else {
                                                    videoTargetJumpPageCache = String(videoNowPage)
                                                }
                                            }
                                            Text(" / \(videoTotalPage)")
                                        }
                                        Button(action: {
                                            if let cInt = Int(videoTargetJumpPageCache) {
                                                videoNowPage = cInt
                                                RefreshVideos()
                                            }
                                            isVideoPageJumpPresented = false
                                        }, label: {
                                            Text("Account.list.go")
                                        })
                                    }
                                })
                                .onTapGesture {
                                    videoTargetJumpPageCache = String(videoNowPage)
                                    isVideoPageJumpPresented = true
                                }
                            if videoNowPage != videoTotalPage {
                                Button(action: {
                                    videoNowPage += 1
                                    RefreshVideos()
                                }, label: {
                                    Text("Account.list.next-page")
                                        .bold()
                                })
                            }
                        }
                    } else {
                        if isNoVideo {
                            Text("Account.list.no-video")
                        } else {
                            ProgressView()
                        }
                    }
                } else if viewSelector == .article {
                    if articles.count != 0 {
                        Section {
                            ForEach(0...articles.count - 1, id: \.self) { i in
                                ArticleCard(articles[i])
                            }
                        }
                        Section {
                            if articleNowPage != 1 {
                                Button(action: {
                                    articleNowPage -= 1
                                    RefreshArticles()
                                }, label: {
                                    Text("Account.list.last-page")
                                        .bold()
                                })
                            }
                            Text("\(articleNowPage) / \(articleTotalPage)")
                                .font(.system(size: 18, weight: .bold))
                                .sheet(isPresented: $isArticalPageJumpPresented, content: {
                                    VStack {
                                        Text("Account.list.goto")
                                            .font(.system(size: 20, weight: .bold))
                                        HStack {
                                            TextField("Account.list.destination", text: $articleTargetJumpPageCache) {
                                                if let cInt = Int(articleTargetJumpPageCache) {
                                                    if cInt <= 0 {
                                                        articleTargetJumpPageCache = "1"
                                                    }
                                                    if cInt > articleTotalPage {
                                                        articleTargetJumpPageCache = String(articleTotalPage)
                                                    }
                                                } else {
                                                    articleTargetJumpPageCache = String(articleNowPage)
                                                }
                                            }
                                            Text(" / \(articleTotalPage)")
                                        }
                                        Button(action: {
                                            if let cInt = Int(articleTargetJumpPageCache) {
                                                articleNowPage = cInt
                                                RefreshArticles()
                                            }
                                            isArticalPageJumpPresented = false
                                        }, label: {
                                            Text("Account.list.go")
                                        })
                                    }
                                })
                                .onTapGesture {
                                    articleTargetJumpPageCache = String(articleNowPage)
                                    isArticalPageJumpPresented = true
                                }
                            if articleNowPage != articleTotalPage {
                                Button(action: {
                                    articleNowPage += 1
                                    RefreshArticles()
                                }, label: {
                                    Text("Account.list.next-page")
                                        .bold()
                                })
                            }
                        }
                    } else {
                        if isNoArticle {
                            Text("Account.list.no-article")
                        } else {
                            ProgressView()
                        }
                    }
                }
            }
            .onAppear {
                if !isVideosLoaded {
                    RefreshVideos()
                }
            }
        }
        
        func RefreshVideos() {
            videos = [[String: String]]()
            let headers: HTTPHeaders = [
                //"accept": "*/*",
                //"accept-encoding": "gzip, deflate, br",
                //"accept-language": "zh-CN,zh;q=0.9",
                //"cookie": "\(sessdata == "" ? "" : "SESSDATA=\(sessdata); ")buvid3=\(globalBuvid3); b_nut=\(Date.now.timeStamp); buvid4=\(globalBuvid4);",
                "cookie": "SESSDATA=\(sessdata); buvid_fp=e651c1a382430ea93631e09474e0b395; buvid3=\(UuidInfoc.gen()); buvid4=buvid4-failed-1",
                //"origin": "https://space.bilibili.com",
                //"referer": "https://space.bilibili.com/\(uid)/video",
                //"User-Agent": "Mozilla/5.0" // Bypass? rdar://gh/SocialSisterYi/bilibili-API-collect/issues/868#1859065874
                "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
            ]
            biliWbiSign(paramEncoded: "mid=\(uid)&ps=50&pn=\(videoNowPage)&dm_img_list=[]&dm_img_str=V2ViR0wgMS4wIChPcGVuR0wgRVMgMi4wIENocm9taXVtKQ&dm_cover_img_str=VjNEIDQuMkJyb2FkY2".base64Encoded()) { signed in
                if let signed {
                    autoRetryRequestApi("https://api.bilibili.com/x/space/wbi/arc/search?\(signed)", headers: headers) { respJson, isSuccess in
                        if isSuccess {
                            if !CheckBApiError(from: respJson) { return }
                            let vlist = respJson["data"]["list"]["vlist"]
                            for video in vlist {
                                videos.append(["Title": video.1["title"].string ?? "[加载失败]", "Length": video.1["length"].string ?? "E", "PlayCount": String(video.1["play"].int ?? -1), "PicUrl": video.1["pic"].string ?? "E", "BV": video.1["bvid"].string ?? "E", "Timestamp": String(video.1["created"].int ?? 0), "DanmakuCount": String(video.1["video_review"].int ?? -1)])
                            }
                            videoTotalPage = Int((respJson["data"]["page"]["count"].int ?? 0) / 50) + 1
                            videoCount = respJson["data"]["page"]["count"].int ?? 0
                            if !isVideosLoaded {
                                if videos.count == 0 {
                                    isNoVideo = true
                                }
                                isVideosLoaded = true
                            }
                        } else {
                            tipWithText("视频列表加载失败，请重试", symbol: "xmark.circle.fill")
                            if !isVideosLoaded {
                                isVideosLoaded = true
                                if videos.count == 0 {
                                    isNoVideo = true
                                }
                            }
                        }
                    }
                }
            }
        }
        func RefreshArticles() {
            articles = [[String: String]]()
            let headers: HTTPHeaders = [
                "accept-language": "en,zh-CN;q=0.9,zh;q=0.8",
                "cookie": "SESSDATA=\(sessdata);buvid3=\(globalBuvid3.isEmpty ? UuidInfoc.gen() : globalBuvid3); buvid4=\(globalBuvid4.isEmpty ? "buvid4-failed-1" : globalBuvid4);",
                "referer": "https://space.bilibili.com/\(uid)/article",
                "User-Agent": "Mozilla/5.0" // Bypass? rdar://gh/SocialSisterYi/bilibili-API-collect/issues/868#1859065874
            ]
            biliWbiSign(paramEncoded: "mid=\(uid)&ps=30&pn=\(articleNowPage)&sort=publish_time&platform=web".base64Encoded()) { signed in
                if let signed {
                    requestJSON("https://api.bilibili.com/x/space/wbi/article?\(signed)", headers: headers) { respJson, isSuccess in
                        if isSuccess {
                            if !CheckBApiError(from: respJson) {
                                isArticlesLoaded = true
                                isNoArticle = articles.isEmpty
                                tipWithText("文章加载失败，可切到视频再切回重试", symbol: "exclamationmark.circle")
                                return
                            }
                            let articlesJson = respJson["data"]["articles"]
                            for article in articlesJson {
                                articles.append(["Title": article.1["title"].string ?? "[加载失败]", "Summary": article.1["summary"].string ?? "[加载失败]", "Type": article.1["categories"][0]["name"].string ?? "", "View": String(article.1["stats"]["view"].int ?? -1), "Like": String(article.1["stats"]["like"].int ?? -1), "Pic": article.1["image_urls"][0].string ?? "E", "CV": String(article.1["id"].int ?? 0)])
                            }
                            articleTotalPage = max(1, Int(ceil(Double(respJson["data"]["count"].int ?? 0) / 30.0)))
                            articalCount = respJson["data"]["count"].int ?? 0
                            if !isArticlesLoaded {
                                if articles.count == 0 {
                                    isNoArticle = true
                                }
                                isArticlesLoaded = true
                            }
                        }
                    }
                }
            }
        }
    }
    #else
    struct FirstPageBase: View {
        var uid: String
        @Binding var userFaceUrl: String
        @Binding var username: String
        @Binding var followCount: Int
        @Binding var fansCount: Int
        @Binding var coinCount: Int
        @Binding var isFollowed: Bool
        @Binding var isSendbMessagePresented: Bool
        @Binding var userSign: String
        @Binding var userLevel: Int
        @Binding var currentExp: Int
        @Binding var nextExp: Int
        @Binding var ipLocation: String
        var isSeniorMember: Bool = false
        @AppStorage("DedeUserID") private var dedeUserID = ""
        @AppStorage("DedeUserID__ckMd5") private var dedeUserID__ckMd5 = ""
        @AppStorage("SESSDATA") private var sessdata = ""
        @AppStorage("bili_jct") private var biliJct = ""
        @State private var isAvatorViewPresented = false
        @State private var isSignDetailPresented = false
        let levelColors = [Color(red: 192/255, green: 192/255, blue: 192/255), //0
                           Color(red: 192/255, green: 192/255, blue: 192/255), //1
                           Color(red: 155/255, green: 208/255, blue: 160/255), //2
                           Color(red: 142/255, green: 203/255, blue: 235/255), //3
                           Color(red: 244/255, green: 190/255, blue: 146/255), //4
                           Color(red: 222/255, green: 111/255, blue: 60/255), //5
                           Color(red: 234/255, green: 51/255, blue: 35/255)]  //6
        var levelColor: Color {
            levelColors[Swift.min(Swift.max(userLevel, 0), 6)]
        }
        var levelPrevColor: Color {
            levelColors[Swift.min(Swift.max(userLevel - 1, 0), 6)]
        }
        var expProgress: Double {
            if userLevel >= 6 { return 1 }
            let minExp = levelMinExp(userLevel)
            guard nextExp > minExp else { return 0 }
            let progress = Double(currentExp - minExp) / Double(nextExp - minExp)
            return Swift.min(Swift.max(progress, 0), 1)
        }
        var expText: String {
            if userLevel >= 6 {
                return "MAX"
            }
            if nextExp <= 0 {
                return "--"
            }
            return "\(Swift.max(currentExp, 0))/\(nextExp)"
        }
        func levelMinExp(_ level: Int) -> Int {
            switch level {
            case 1: return 0
            case 2: return 200
            case 3: return 1500
            case 4: return 4500
            case 5: return 10800
            case 6: return 28800
            default: return 0
            }
        }
        /// 名字固定 16pt：放得下就按 16pt 原样显示，不再自己缩字号
        /// （之前挂着 0.7 下限缩，中文短名字比拉丁名字宽，一挤就被缩成小字）
        @ViewBuilder private var watchNameText: some View {
            Text(username.isEmpty ? " " : username)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(Color(hex: 0xFB7299))
                .lineLimit(1)
                .redacted(reason: username.isEmpty ? .placeholder : [])
        }
        /// 兜底版：徽章已经下移、名字独占整行时才允许缩，最后一层不撑破屏幕
        @ViewBuilder private var watchNameTextFitted: some View {
            Text(username.isEmpty ? " " : username)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(Color(hex: 0xFB7299))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .redacted(reason: username.isEmpty ? .placeholder : [])
        }
        var body: some View {
            VStack(spacing: 6) {
                Spacer(minLength: 0)
                // watchHeaderGroupCentered：头像 + 名字/等级/关注粉丝 当一整组
                // 外层 spacing 为 0，避免两端 Spacer 各自再撑 10pt；头像与名字的 10pt 间隔交给内层
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    HStack(alignment: .center, spacing: 10) {
                    if userFaceUrl != "" {
                        WebImage(url: URL(string: userFaceUrl + "@100w_100h"))
                            .resizable()
                            .frame(width: 52, height: 52)
                            .clipShape(Circle())
                            .onTapGesture {
                                isAvatorViewPresented = true
                            }
                            .sheet(isPresented: $isAvatorViewPresented, content: { ImageViewerView(url: userFaceUrl) })
                    } else {
                        Circle()
                            .foregroundColor(Color(hex: 0x3D3D3D))
                            .frame(width: 52, height: 52)
                            .redacted(reason: .placeholder)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        // 名字永远只占一行：放得下时等级徽章跟在右边，放不下时徽章下移一行、名字独占整行
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 5) {
                                watchNameText
                                if userLevel > 0 && dedeUserID != uid {
                                    WatchLevelBadge(level: userLevel, tint: levelColor, height: 11, isSeniorMember: isSeniorMember)
                                }
                            }
                            // 放得下就用内容自然宽（不再撑满），短信息流的文字列贴着内容，整组居中不偏左
                            .fixedSize(horizontal: true, vertical: false)
                            VStack(alignment: .leading, spacing: 3) {
                                watchNameTextFitted
                                if userLevel > 0 && dedeUserID != uid {
                                    WatchLevelBadge(level: userLevel, tint: levelColor, height: 11, isSeniorMember: isSeniorMember)
                                }
                            }
                            // 长名字走这一版才封顶，留出居中余量；0.7 下限缩，不撑破屏幕
                            .frame(maxWidth: 118, alignment: .leading)
                        }
                        // watchHeaderGroupCentered：短内容不给死宽，列宽跟着内容走，整组才真居中
                        HStack(alignment: .top, spacing: 12) {
                            NavigationLink(destination: { FollowListView(viewUserId: uid) }, label: {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(followCount != -1 ? String(followCount) : "114")
                                        .font(.system(size: 16))
                                        .redacted(reason: followCount == -1 ? .placeholder : [])
                                    Text("Account.subscribed")
                                        .font(.system(size: 11))
                                        .opacity(0.6)
                                        .lineLimit(1)
                                }
                            })
                            .buttonStyle(.plain)
                            NavigationLink(destination: { FansListView(viewUserId: uid) }, label: {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(fansCount != -1 ? String(fansCount).shorter() : "114")
                                        .font(.system(size: 16))
                                        .redacted(reason: fansCount == -1 ? .placeholder : [])
                                    Text("Account.followers")
                                        .font(.system(size: 11))
                                        .opacity(0.6)
                                        .lineLimit(1)
                                }
                            })
                            .buttonStyle(.plain)
                            // 自己的主页也跟别人主页一样：文字列按内容宽，整组一起居中
                        }
                    }
                    }
                    Spacer(minLength: 0)
                    // 自己主页不再额外加右侧留白，整组和最新版别人主页完全一致
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                if dedeUserID == uid {
                    HStack(spacing: 5) {
                        // 自己的主页也用矢量徽章：素材 png 没有透明通道，贴出来带黑底毛边
                        WatchLevelBadge(level: userLevel, tint: levelColor, height: 10, isSeniorMember: isSeniorMember)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.white.opacity(0.18))
                                Capsule()
                                    .fill(LinearGradient(colors: [levelPrevColor, levelColor], startPoint: .leading, endPoint: .trailing))
                                    .frame(width: (nextExp > 0 || userLevel >= 6) ? Swift.max(geo.size.width * expProgress, 5) : 0)
                            }
                        }
                        .frame(height: 4)
                        Text(expText)
                            .font(.system(size: 8, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16)
                }
                if !userSign.isEmpty {
                    Text(userSign)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .padding(.horizontal, 12)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if userSign.count > 24 {
                                isSignDetailPresented = true
                            }
                        }
                        .navigationDestination(isPresented: $isSignDetailPresented) {
                            SignDetailView(text: userSign)
                                .navigationTitle("简介")
                        }
                }
                HStack(spacing: 9) {
                    HStack(spacing: 2) {
                        Image(systemName: "person.text.rectangle")
                            .font(.system(size: 9))
                        Text(uid)
                            .font(.system(size: 10))
                    }
                    if !ipLocation.isEmpty {
                        HStack(spacing: 3) {
                            // 官方样式：圆角方框 + 小号 IP，框高约等于 id 文字高
                            Text("IP")
                                .font(.system(size: 7, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 1.8)
                                .padding(.vertical, 1.2)
                                .overlay(RoundedRectangle(cornerRadius: 3)
                                    .strokeBorder(Color.secondary.opacity(0.9), lineWidth: 0.9))
                            Text(watchIPLocationShort(ipLocation))
                                .font(.system(size: 10))
                                .lineLimit(1)
                        }
                    }
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                Spacer(minLength: 0)
            }
        }
    }
    struct SecondPageBase: View {
        var uid: String
        @Binding var officialType: Int
        @Binding var officialTitle: String
        @Binding var userSign: String
        @Binding var userLevel: Int
        @Binding var vipLabel: String
        let levelColors = [Color(red: 192/255, green: 192/255, blue: 192/255), //0
                           Color(red: 192/255, green: 192/255, blue: 192/255), //1
                           Color(red: 155/255, green: 208/255, blue: 160/255), //2
                           Color(red: 142/255, green: 203/255, blue: 235/255), //3
                           Color(red: 244/255, green: 190/255, blue: 146/255), //4
                           Color(red: 222/255, green: 111/255, blue: 60/255), //5
                           Color(red: 234/255, green: 51/255, blue: 35/255)]  //6
        var body: some View {
            VStack {
                HStack {
                    Image(systemName: "person.text.rectangle")
                        .foregroundColor(.secondary)
                        .frame(width: 20, height: 20)
                    Text(uid)
                        .font(.system(size: 15))
                    Spacer()
                }
                if officialType != -1 {
                    HStack {
                        Image(systemName: "bolt.circle")
                            .foregroundColor(officialType == 0 ? Color(hex: 0xFDD663) : Color(hex: 0xA0C0F4))
                            .frame(width: 20, height: 20)
                        Text("\(Text(String(localized: "Account.certification")).bold())\n\(officialTitle)")
                            .font(.system(size: 15))
                        Spacer()
                    }
                }
                if !vipLabel.isEmpty {
                    HStack {
                        WebImage(url: URL(string: "https://s1.hdslb.com/bfs/seed/jinkela/short/user-avatar/big-vip.svg"))
                            .resizable()
                            .frame(width: 20, height: 20)
                        Text(vipLabel)
                            .font(.system(size: 15))
                            .bold()
                        Spacer()
                    }
                }
                HStack {
                    Image(systemName: "graduationcap.circle")
                        .foregroundColor(levelColors[Swift.min(Swift.max(userLevel, 0), 6)])
                        .frame(width: 20, height: 20)
                    Text("Lv\(userLevel)")
                        .font(.system(size: 15))
                        .bold()
                    Spacer()
                }
                HStack {
                    VStack {
                        Image(systemName: "info.circle")
                            .foregroundColor(.secondary)
                            .frame(width: 20, height: 20)
                        Spacer()
                    }
                    Text(userSign)
                        .font(.system(size: 14))
                        .foregroundColor(.secondary)
                    //                            .opacity(0.6)
                    Spacer()
                }
            }
            .padding()
        }
    }
    struct VideosListBase: View {
        var uid: String
        /// 导航容器背景取色（头像平均色），和 TabView 上用同一份，切到动态页才不会掉成黑底
        var backgroundHex: String = ""
        @Binding var username: String
        @Binding var videos: [[String: String]]
        @Binding var articles: [[String: String]]
        @Binding var viewSelector: UserDetailViewPubsType
        @Binding var videoCount: Int
        @Binding var articalCount: Int
        @AppStorage("DedeUserID") private var dedeUserID = ""
        @AppStorage("DedeUserID__ckMd5") private var dedeUserID__ckMd5 = ""
        @AppStorage("SESSDATA") private var sessdata = ""
        @AppStorage("bili_jct") private var biliJct = ""
        @AppStorage("CachedBiliTicket") private var cachedBiliTicket = ""
        @State private var isNoVideo = false
        @State private var isNoArticle = false
        @State private var isVideosLoaded = false
        @State private var isArticlesLoaded = false
        @State private var videoTotalPage = 1
        @State private var videoNowPage = 1
        @State private var articleTotalPage = 1
        @State private var articleNowPage = 1
        @State private var isVideoPageJumpPresented = false
        @State private var videoTargetJumpPageCache = ""
        @State private var isArticalPageJumpPresented = false
        @State private var articleTargetJumpPageCache = ""
        @State private var isVideoLoadFailed = false
        /// 当前列表是首屏缓存（不是网络刚拉回来的），后台刷新失败时不要弹「第 1 页加载失败」吓人
        @State private var isShowingCachedVideos = false
        @State private var isPageLoading = false
        @State private var pageLoadFailed = false
        @State private var pageLoadTimedOut = false
        @State private var pageLoadSeq = 0
        @State private var videosLoadSeq = 0
        /// 首次/整页刷新是否正在飞：避免 onAppear 重复触发时又清空一次列表
        @State private var isVideosListLoading = false
        var body: some View {
            VStack {
                ifContainer(viewSelector != .dynamic) { content in
                    List { content }
                } false: { content in
                    ScrollView {
                        VStack {
                            content
                        }
                    }
                } containing: {
                    if viewSelector == .video {
                        if !videos.isEmpty {
                            Section {
                                ForEach(0..<videos.count, id: \.self) { i in
                                    if videos[i]["IsSeasonArchive"] != "true" {
                                        VideoCard(["Pic": videos[i]["PicUrl"]!, "Title": videos[i]["Title"]!, "BV": videos[i]["BV"]!, "UP": username, "View": videos[i]["PlayCount"]!, "Danmaku": videos[i]["DanmakuCount"]!])
                                    } else {
                                        NavigationLink(destination: { SeasonArchiveListView(mid: videos[i]["MID"]!, seasonID: videos[i]["SeasonID"]!, username: username) }, label: {
                                            VStack {
                                                HStack {
                                                    WebImage(url: URL(string: videos[i]["PicUrl"]! + "@100w")!, options: [.progressiveLoad, .scaleDownLargeImages])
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
                                                    Text(videos[i]["Title"]!)
                                                        .font(.system(size: 14, weight: .bold))
                                                        .lineLimit(2)
                                                        .multilineTextAlignment(.leading)
                                                    Spacer()
                                                }
                                                HStack {
                                                    Image(systemName: "play.circle")
                                                    Text(videos[i]["PlayCount"]!.shorter())
                                                        .offset(x: -3)
                                                    Image(systemName: "square.3.layers.3d")
                                                    Text(videos[i]["EPCount"]!)
                                                        .offset(x: -3)
                                                    Spacer()
                                                }
                                                .lineLimit(1)
                                                .font(.system(size: 11))
                                                .foregroundColor(.gray)
                                            }
                                        })
                                    }
                                }
                            }
                            Section {
                                HStack {
                                    if videoNowPage != 1 {
                                        Button(action: {
                                            gotoVideoPage(videoNowPage - 1)
                                        }, label: {
                                            Image(systemName: "chevron.left")
                                                .bold()
                                        })
                                        // rdar://so?56576298
                                        .buttonStyle(.bordered)
                                        .buttonBorderShape(.roundedRectangle(radius: 0))
                                        .frame(width: 30)
                                    }
                                    Spacer()
                                    Text("\(videoNowPage) / \(videoTotalPage)")
                                        .font(.system(size: 18, weight: .bold))
                                        .sheet(isPresented: $isVideoPageJumpPresented, content: {
                                            VStack {
                                                Text("Account.list.goto")
                                                    .font(.system(size: 20, weight: .bold))
                                                HStack {
                                                    TextField("Account.list.destination", text: $videoTargetJumpPageCache) {
                                                        if let cInt = Int(videoTargetJumpPageCache) {
                                                            if cInt <= 0 {
                                                                videoTargetJumpPageCache = "1"
                                                            }
                                                            if cInt > videoTotalPage {
                                                                videoTargetJumpPageCache = String(videoTotalPage)
                                                            }
                                                        } else {
                                                            videoTargetJumpPageCache = String(videoNowPage)
                                                        }
                                                    }
                                                    Text(" / \(videoTotalPage)")
                                                }
                                                Button(action: {
                                                    if let cInt = Int(videoTargetJumpPageCache) {
                                                        gotoVideoPage(cInt)
                                                    }
                                                    isVideoPageJumpPresented = false
                                                }, label: {
                                                    Text("Account.list.go")
                                                })
                                            }
                                        })
                                        .onTapGesture {
                                            videoTargetJumpPageCache = String(videoNowPage)
                                            isVideoPageJumpPresented = true
                                        }
                                    Spacer()
                                    if videoNowPage != videoTotalPage {
                                        Button(action: {
                                            gotoVideoPage(videoNowPage + 1)
                                        }, label: {
                                            Image(systemName: "chevron.right")
                                                .bold()
                                        })
                                        .buttonStyle(.bordered)
                                        .buttonBorderShape(.roundedRectangle(radius: 0))
                                        .frame(width: 30)
                                    }
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                if isPageLoading {
                                    HStack(spacing: 4) {
                                        ProgressView()
                                        Text("正在加载第 \(videoNowPage) 页…")
                                    }
                                    .font(.system(size: 11))
                                } else if pageLoadFailed || pageLoadTimedOut {
                                    // 分页超时/失败都停在这里等一次手动重试，不清掉已经显示的上一页内容
                                    Button(action: {
                                        gotoVideoPage(videoNowPage)
                                    }, label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: "arrow.clockwise")
                                            Text(pageLoadTimedOut ? "第 \(videoNowPage) 页超时，点此重试" : "第 \(videoNowPage) 页加载失败，点此重试")
                                        }
                                        .font(.system(size: 11, weight: .semibold))
                                    })
                                    .buttonStyle(.bordered)
                                    .buttonBorderShape(.roundedRectangle(radius: 10))
                                }
                            }
                            .listRowBackground(Color.clear)
                        } else {
                            if isVideoLoadFailed || pageLoadFailed || pageLoadTimedOut {
                                Button {
                                    isVideoLoadFailed = false
                                    pageLoadFailed = false
                                    pageLoadTimedOut = false
                                    isVideosListLoading = false
                                    refreshVideos()
                                } label: {
                                    Label("加载失败，轻点重试", systemImage: "arrow.clockwise")
                                }
                            } else if isNoVideo {
                                Text("Account.list.no-video")
                            } else {
                                ProgressView()
                            }
                        }
                    } else if viewSelector == .article {
                        Section {
                            if articles.count != 0 {
                                ForEach(0...articles.count - 1, id: \.self) { i in
                                    NavigationLink(destination: { ArticleView(cvid: articles[i]["CV"]!) }, label: {
                                        VStack {
                                            Text(articles[i]["Title"]!)
                                                .font(.system(size: 16, weight: .bold))
                                                .lineLimit(3)
                                            HStack {
                                                VStack {
                                                    Text(articles[i]["Summary"]!)
                                                        .font(.system(size: 10, weight: .bold))
                                                        .lineLimit(3)
                                                        .foregroundColor(.gray)
                                                    HStack {
                                                        Text(articles[i]["Type"]!)
                                                            .font(.system(size: 10))
                                                            .lineLimit(1)
                                                            .foregroundColor(.gray)
                                                        Label(articles[i]["View"]!, systemImage: "eye.fill")
                                                            .font(.system(size: 10))
                                                            .lineLimit(1)
                                                            .foregroundColor(.gray)
                                                        Label(articles[i]["Like"]!, systemImage: "hand.thumbsup.fill")
                                                            .font(.system(size: 10))
                                                            .lineLimit(1)
                                                            .foregroundColor(.gray)
                                                    }
                                                }
                                                WebImage(url: URL(string: articles[i]["Pic"]! + "@60w"), options: [.progressiveLoad])
                                                    .cornerRadius(5)
                                            }
                                        }
                                    })
                                    .buttonBorderShape(.roundedRectangle(radius: 14))
                                }
                            } else {
                                if isNoArticle {
                                    Text("Account.list.no-article")
                                } else {
                                    ProgressView()
                                }
                            }
                        }
                        Section {
                            HStack {
                                if articleNowPage != 1 {
                                    Button(action: {
                                        articleNowPage -= 1
                                        refreshArticles()
                                    }, label: {
                                        Image(systemName: "chevron.left")
                                            .bold()
                                    })
                                    .buttonStyle(.bordered)
                                    .buttonBorderShape(.roundedRectangle(radius: 0))
                                    .frame(width: 30)
                                }
                                Spacer()
                                Text("\(articleNowPage) / \(articleTotalPage)")
                                    .font(.system(size: 18, weight: .bold))
                                    .sheet(isPresented: $isArticalPageJumpPresented, content: {
                                        VStack {
                                            Text("Account.list.goto")
                                                .font(.system(size: 20, weight: .bold))
                                            HStack {
                                                TextField("Account.list.destination", text: $articleTargetJumpPageCache) {
                                                    if let cInt = Int(articleTargetJumpPageCache) {
                                                        if cInt <= 0 {
                                                            articleTargetJumpPageCache = "1"
                                                        }
                                                        if cInt > articleTotalPage {
                                                            articleTargetJumpPageCache = String(articleTotalPage)
                                                        }
                                                    } else {
                                                        articleTargetJumpPageCache = String(articleNowPage)
                                                    }
                                                }
                                                Text(" / \(articleTotalPage)")
                                            }
                                            Button(action: {
                                                if let cInt = Int(articleTargetJumpPageCache) {
                                                    articleNowPage = cInt
                                                    refreshArticles()
                                                }
                                                isArticalPageJumpPresented = false
                                            }, label: {
                                                Text("Account.list.go")
                                            })
                                        }
                                    })
                                    .onTapGesture {
                                        articleTargetJumpPageCache = String(articleNowPage)
                                        isArticalPageJumpPresented = true
                                    }
                                Spacer()
                                if articleNowPage != articleTotalPage {
                                    Button(action: {
                                        articleNowPage += 1
                                        refreshArticles()
                                    }, label: {
                                        Image(systemName: "chevron.right")
                                            .bold()
                                    })
                                    .buttonStyle(.bordered)
                                    .buttonBorderShape(.roundedRectangle(radius: 0))
                                    .frame(width: 30)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .listRowBackground(Color.clear)
                    } else if viewSelector == .dynamic {
                        UserDynamicListView(uid: uid)
                    }
                }
            }
            .onAppear {
                if !isVideosLoaded {
                    refreshVideos()
                }
            }
            .onChange(of: viewSelector) {
                switch viewSelector {
                case .video:
                    break
                case .article:
                    refreshArticles()
                case .dynamic:
                    break
                }
            }
            .containerBackground(for: .navigation) {
                // 动态页是裸 ScrollView，TabView 那层的 containerBackground 传不进来，
                // 切过去会露出系统默认黑底（看起来像多了块黑蒙版），这里自己补同色渐变
                UserPageNavigationBackground(hex: backgroundHex)
            }
        }
        
        func gotoVideoPage(_ page: Int) {
            guard page >= 1 else { return }
            videoNowPage = page
            pageLoadFailed = false
            pageLoadTimedOut = false
            isPageLoading = true
            pageLoadSeq += 1
            let seq = pageLoadSeq
            refreshVideos(keepList: true)
            // 10 秒还没回来就当超时（现在只重试一次、退避 0.5s/1.2s，够用了），
            // 给用户一个能点的刷新，而不是干等
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
                if isPageLoading && seq == pageLoadSeq {
                    pageLoadTimedOut = true
                    // 关键：超时也要把 loading 解开。
                    // 以前只置 pageLoadTimedOut，isPageLoading 还是 true，
                    // 底部分支永远走「正在加载第 N 页…」，重试按钮根本不出现
                    isPageLoading = false
                    isVideosListLoading = false
                    tipWithText("第 \(videoNowPage) 页加载超时，点按钮重试", symbol: "clock.fill")
                }
            }
        }
        /// 视频列表加载：整段重写。
        /// 慢的根因三条，一起解决：
        /// 1. ps=50：动态接口一次只给 20 条，手表一屏根本滚不到第 50 条，
        ///    却要多解析 2.5 倍 JSON、多下 2.5 倍封面 → 改成 20；
        /// 2. 重试叠了两层（autoRetryRequestApi 内部退避 + 外层再退避 3s/6s），
        ///    一次风控能拖十几秒 → 只留一层，且只对风控码重试一次，退避压到 0.5s/1.2s；
        /// 3. 每次进页面都是空白等网络 → 加首屏缓存（按 mid 存一周），
        ///    重进先把上次的内容摆上去，请求回来再整段替换。
        /// 失败一律保留「轻点重试」按钮，并且不清掉已经显示出来的内容。
        func refreshVideos(retryCount: Int = 0, keepList: Bool = false, token: Int? = nil) {
            // videosLoadSeq：每次全新刷新领一个序号，迟到的旧请求/旧重试一律丢弃，
            // 否则它清空列表后再失败，会出现「视频闪一下又变成加载失败」
            let loadToken: Int
            if let token {
                loadToken = token
            } else {
                // 正在加载时重复触发 onAppear 不能先自增序号再 return：
                // 否则会把在途请求和看门狗的 token 一起作废，页面永远停在转圈且没有重试按钮
                if !keepList && retryCount == 0 && isVideosListLoading {
                    return
                }
                videosLoadSeq += 1
                loadToken = videosLoadSeq
                if !keepList {
                    isVideoLoadFailed = false
                }
            }
            guard loadToken == videosLoadSeq else { return }
            if !keepList && retryCount == 0 {
                isVideosListLoading = true
                isNoVideo = false
                // 看门狗：网络一直不回时也要把 loading 解开并露出重试按钮；
                // 已经展示缓存内容时不报错、不弹提示，避免「其实没出错却提示第一页加载错误」
                let watchdogToken = loadToken
                DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
                    guard isVideosListLoading, watchdogToken == videosLoadSeq else { return }
                    isVideosListLoading = false
                    isPageLoading = false
                    if videos.isEmpty {
                        isVideosLoaded = true
                        isVideoLoadFailed = true
                    }
                }
                // 缓存秒开：先把上次这一页摆上去，网络回来再整段替换
                if videoNowPage == 1, let cached = kariSpaceVideoCacheRead(uid: uid) {
                    videos = cached
                    isShowingCachedVideos = true
                    isVideosLoaded = true
                    isPageLoading = false
                    isVideoLoadFailed = false
                } else {
                    isShowingCachedVideos = false
                    videos.removeAll()
                }
            }
            let headers: HTTPHeaders = [
                "accept": "*/*",
                "accept-encoding": "gzip, deflate, br",
                "accept-language": "zh-CN,zh;q=0.9",
                // buvid3 必须稳定：之前每次请求现生成一个，服务端当成异常客户端直接风控
                "cookie": { () -> String in
                    var parts = ["SESSDATA=\(sessdata)"]
                    parts.append("buvid3=\(fallbackBuvid3)")
                    if !globalBuvid4.isEmpty {
                        parts.append("buvid4=\(globalBuvid4)")
                    }
                    if !cachedBiliTicket.isEmpty {
                        parts.append("bili_ticket=\(cachedBiliTicket)")
                    }
                    return parts.joined(separator: "; ")
                }(),
                "origin": "https://space.bilibili.com",
                "referer": "https://space.bilibili.com/\(uid)/video",
                "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
            ]
            guard !uid.isEmpty else {
                // 有些入口（详情页 / 动态卡）拿不到 mid，发出去也是 -400，直接给可点的重试
                tipWithText("UP 主信息缺失，请返回重进", symbol: "exclamationmark.circle.fill")
                isVideosLoaded = true
                isPageLoading = false
                isVideoLoadFailed = videos.isEmpty
                pageLoadFailed = !videos.isEmpty
                isVideosListLoading = false
                return
            }
            let page = videoNowPage
            biliWbiSign(paramEncoded: "mid=\(uid)&ps=\(kariSpaceVideoPageSize)&pn=\(page)&platform=web&dm_img_list=[]&dm_img_str=V2ViR0wgMS4wIChPcGVuR0wgRVMgMi4wIENocm9taXVtKQ&dm_cover_img_str=VjNEIDQuMkJyb2FkY2".base64Encoded()) { signed in
                guard loadToken == videosLoadSeq else { return }
                guard let signed else {
                    tipWithText("视频列表签名失败，点刷新重试", symbol: "xmark.circle.fill")
                    isVideosLoaded = true
                    isPageLoading = false
                    isVideoLoadFailed = videos.isEmpty
                    pageLoadFailed = !videos.isEmpty
                    isVideosListLoading = false
                    return
                }
                requestJSON("https://api.bilibili.com/x/space/wbi/arc/search?\(signed)", headers: headers) { respJson, isSuccess in
                    guard loadToken == videosLoadSeq else { return }
                    if isSuccess && CheckBApiError(from: respJson, noTip: true) {
                        isVideoLoadFailed = false
                        let vlist = respJson["data"]["list"]["vlist"]
                        var collected = [[String: String]]()
                        for video in vlist {
                            var data = ["Title": video.1["title"].string ?? "[加载失败]", "Length": video.1["length"].string ?? "E", "PlayCount": String(video.1["play"].int ?? -1), "PicUrl": video.1["pic"].string ?? "E", "BV": video.1["bvid"].string ?? "E", "Timestamp": String(video.1["created"].int ?? 0), "DanmakuCount": String(video.1["video_review"].int ?? -1)]
                            if video.1["meta"].dictionary != nil && video.1["meta"]["sign_state"].int != 0 {
                                let season = video.1["meta"]
                                data.updateValue(season["title"].string ?? "[加载失败]", forKey: "Title")
                                data.updateValue(season["cover"].string ?? "E", forKey: "PicUrl")
                                data.updateValue(String(season["id"].int ?? -1), forKey: "SeasonID")
                                data.updateValue(String(season["mid"].int64 ?? 1), forKey: "MID")
                                data.updateValue(String(season["ep_count"].int ?? -1), forKey: "EPCount")
                                data.updateValue("true", forKey: "IsSeasonArchive")
                            }
                            collected.append(data)
                        }
                        videos = collected
                        // 首屏存一份，下次进主页先摆这个
                        if page == 1 {
                            kariSpaceVideoCacheWrite(uid: uid, videos: collected)
                        }
                        isShowingCachedVideos = false
                        isPageLoading = false
                        isVideosListLoading = false
                        pageLoadFailed = false
                        pageLoadTimedOut = false
                        isVideoLoadFailed = false
                        isVideosLoaded = true
                        isNoVideo = collected.isEmpty
                        videoTotalPage = max(1, (respJson["data"]["page"]["count"].int ?? 0) / kariSpaceVideoPageSize + 1)
                        videoCount = respJson["data"]["page"]["count"].int ?? 0
                    } else {
                        let apiCode = respJson["code"].int ?? -1
                        // 只对风控/限流重试一次，而且退避很短：
                        // 以前 -352 要等 3s、-799 要等 6s，外加 autoRetry 的 0.6*n，看着就像卡死
                        if retryCount < 1 && (!isSuccess || apiCode == -352 || apiCode == -799 || apiCode == -509) {
                            if apiCode == -352 {
                                clearWbiKeyCache()
                            }
                            let delay: Double = isSuccess ? (apiCode == -799 ? 1.2 : 0.5) : 0.4
                            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                                refreshVideos(retryCount: retryCount + 1, keepList: true, token: loadToken)
                            }
                            return
                        }
                        // 列表里有内容时保留已有内容（晚到的失败不该盖掉已经看到的东西）；
                        // 但如果只是首屏缓存的后台刷新失败，不弹「第 1 页加载失败」打扰用户。
                        if !videos.isEmpty {
                            if page == 1 && isShowingCachedVideos {
                                isVideoLoadFailed = false
                                pageLoadFailed = false
                                pageLoadTimedOut = false
                            } else {
                                tipWithText("第 \(page) 页加载失败，点刷新重试", symbol: "xmark.circle.fill")
                                pageLoadFailed = true
                                isVideoLoadFailed = false
                            }
                        } else {
                            // 空列表不能只置 pageLoadFailed：页面空态只认 isVideoLoadFailed，
                            // 否则会出现「提示加载失败但没有重试按钮，一直转圈」
                            tipWithText("视频列表加载失败，轻点重试", symbol: "xmark.circle.fill")
                            isVideoLoadFailed = true
                            pageLoadFailed = false
                            pageLoadTimedOut = false
                            isNoVideo = false
                        }
                        isVideosLoaded = true
                        isPageLoading = false
                        isVideosListLoading = false
                    }
                }
            }
        }

        func refreshArticles() {
            articles = [[String: String]]()
            let headers: HTTPHeaders = [
                "accept-language": "en,zh-CN;q=0.9,zh;q=0.8",
                "cookie": "SESSDATA=\(sessdata);buvid3=\(globalBuvid3.isEmpty ? UuidInfoc.gen() : globalBuvid3); buvid4=\(globalBuvid4.isEmpty ? "buvid4-failed-1" : globalBuvid4);",
                "referer": "https://space.bilibili.com/\(uid)/article",
                "User-Agent": "Mozilla/5.0" // Bypass? rdar://gh/SocialSisterYi/bilibili-API-collect/issues/868#1859065874
            ]
            biliWbiSign(paramEncoded: "mid=\(uid)&ps=30&pn=\(articleNowPage)&sort=publish_time&platform=web".base64Encoded()) { signed in
                if let signed {
                    requestJSON("https://api.bilibili.com/x/space/wbi/article?\(signed)", headers: headers) { respJson, isSuccess in
                        if isSuccess {
                            DispatchQueue(label: "com.darock.DarockBili.Article-Load", qos: .userInitiated).async {
                                if !CheckBApiError(from: respJson) {
                                    DispatchQueue.main.async {
                                        isArticlesLoaded = true
                                        isNoArticle = articles.isEmpty
                                        tipWithText("文章加载失败，可切到视频再切回重试", symbol: "exclamationmark.circle")
                                    }
                                    return
                                }
                                let articlesJson = respJson["data"]["articles"]
                                for article in articlesJson {
                                    articles.append(["Title": article.1["title"].string ?? "[加载失败]", "Summary": article.1["summary"].string ?? "[加载失败]", "Type": article.1["categories"][0]["name"].string ?? "", "View": String(article.1["stats"]["view"].int ?? -1), "Like": String(article.1["stats"]["like"].int ?? -1), "Pic": article.1["image_urls"][0].string ?? "E", "CV": String(article.1["id"].int ?? 0)])
                                }
                                articleTotalPage = max(1, Int(ceil(Double(respJson["data"]["count"].int ?? 0) / 30.0)))
                                articalCount = respJson["data"]["count"].int ?? 0
                                if !isArticlesLoaded {
                                    if articles.count == 0 {
                                        isNoArticle = true
                                    }
                                    isArticlesLoaded = true
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    #endif
}

struct ModifyUserRelation: Codable {
    let fid: Int64
    let act: Int
    var re_src: Int = 11
    let csrf: String
}

enum UserDetailViewPubsType {
    case video
    case article
    case dynamic
}

/// 简介全文页：从用户页简介点「…」进来，可滚动查看完整内容
struct SignDetailView: View {
    var text: String
    var body: some View {
        ScrollView {
            Text(text)
                .font(.system(size: 13))
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
        }
    }
}

struct UserDetailView_Previews: PreviewProvider {
    static var previews: some View {
        UserDetailView(uid: "356891781")
    }
}


#if os(watchOS)
/// 稿件/动态页自己的导航背景：和 TabView 上那份同色，避免动态页露黑底
private struct UserPageNavigationBackground: View {
    var hex: String
    var body: some View {
        if hex.isEmpty {
            Rectangle().fill(Color.accentColor.gradient)
        } else {
            let sanitized = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
            if sanitized.count == 6, let intValue = Int(sanitized, radix: 16) {
                Rectangle().fill(Color(red: Double((intValue >> 16) & 0xFF) / 255.0,
                      green: Double((intValue >> 8) & 0xFF) / 255.0,
                      blue: Double(intValue & 0xFF) / 255.0).gradient)
            } else {
                Rectangle().fill(Color.accentColor.gradient)
            }
        }
    }
}
#endif

/// 「IP属地：安徽」→「属地：安徽」；给的是「安徽」就补成「属地：安徽」
func watchIPLocationShort(_ raw: String) -> String {
    var s = raw
    if s.hasPrefix("IP") { s = String(s.dropFirst(2)) }
    if !s.hasPrefix("属地") { s = "属地：" + s }
    return s
}
