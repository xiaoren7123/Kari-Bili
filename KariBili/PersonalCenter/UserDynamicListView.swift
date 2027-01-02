//
//
//  UserDynamicListView.swift
//  KariBili
//
//  Created by memz233 on 2024/2/14.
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
#if os(watchOS)
import WatchKit
#endif
import Alamofire
import SwiftyJSON
import DarockFoundation
import SDWebImageSwiftUI

struct UserDynamicListView: View {
    var uid: String
    @AppStorage("DedeUserID") private var dedeUserID = ""
    @AppStorage("DedeUserID__ckMd5") private var dedeUserID__ckMd5 = ""
    @AppStorage("SESSDATA") private var sessdata = ""
    @AppStorage("bili_jct") private var biliJct = ""
    @State private var dynamics = [[String: Any?]]()
    @State private var isLoaded = false
    @State private var lastDynamicID = ""
    @State private var isLoadingNew = false
    @State private var isDynamicAllLoaded = false
    #if os(watchOS)
    @State private var isDynamicImagePresented = [[Bool]]()
    #endif
    var body: some View {
        WatchFixedScroll {
            Section {
                ForEach(0..<dynamics.count, id: \.self) { i in
                    #if os(watchOS)
                    WatchDynamicCard(dynamic: dynamics[i])
                        .frame(maxWidth: .infinity, alignment: .leading)
                    #else
                    VStack {
                        if dynamics[i]["WithText"]! as! String != "" {
                            NavigationLink(destination: { DynamicDetailView(dynamicDetails: dynamics[i]) }, label: {
                                HStack {
                                    LinkDetectText(inputURL: Binding<String>(get: {
                                        dynamics[i]["WithText"]! as! String
                                    }, set: { _ in }))
                                    .font(.system(size: 16))
                                    Spacer()
                                }
                            })
                            .buttonStyle(.plain)
                        }
                        if dynamics[i]["Type"]! as! BiliDynamicType == .draw {
                            if let draws = dynamics[i]["Draws"] as? [[String: String]] {
                                #if !os(watchOS)
                                LazyVGrid(columns: [GridItem(.fixed((UIScreen.main.bounds.width - 50) / 3)), GridItem(.fixed((UIScreen.main.bounds.width - 50) / 3)), GridItem(.fixed((UIScreen.main.bounds.width - 50) / 3))]) {
                                    ForEach(0..<draws.count, id: \.self) { j in
                                        VStack {
                                            NavigationLink(destination: { ImageViewerView(url: draws[j]["Src"]!) }) {
                                                WebImage(url: URL(string: draws[j]["Src"]!), options: [.progressiveLoad])
                                                    .resizable()
                                                    .scaledToFit()
                                                    .cornerRadius(5)
                                            }
                                        }
                                    }
                                }
                                #else
                                LazyVGrid(columns: [GridItem(.fixed(50)), GridItem(.fixed(50)), GridItem(.fixed(50))]) {
                                    ForEach(0..<draws.count, id: \.self) { j in
                                        if isDynamicImagePresented[i].count > j {
                                            WebImage(url: URL(string: draws[j]["Src"]! + "@60w_40h"), options: [.progressiveLoad])
                                                .cornerRadius(5)
                                                .onTapGesture {
                                                    isDynamicImagePresented[i][j] = true
                                                }
                                                .navigationDestination(isPresented: $isDynamicImagePresented[i][j]) {
                                                    ImageViewerView(url: draws[j]["Src"]!)
                                                }
                                        }
                                    }
                                }
                                #endif
                            }
                        } else if dynamics[i]["Type"]! as! BiliDynamicType == .video {
                            if let archive = dynamics[i]["Archive"] as? [String: String] {
                                VideoCard(archive)
                            }
                        } else if dynamics[i]["Type"]! as! BiliDynamicType == .live {
                            if let liveInfo = dynamics[i]["Live"] as? [String: String] {
                                NavigationLink(destination: { LiveDetailView(liveDetails: liveInfo) }, label: {
                                    VStack {
                                        HStack {
                                            WebImage(url: URL(string: liveInfo["Cover"]! + "@50w")!, options: [.progressiveLoad, .scaleDownLargeImages])
                                                .placeholder {
                                                    RoundedRectangle(cornerRadius: 7)
                                                        .frame(width: 50)
                                                        .foregroundColor(Color(hex: 0x3D3D3D))
                                                        .redacted(reason: .placeholder)
                                                }
                                                .cornerRadius(7)
                                            Text(liveInfo["Title"]!)
                                                .font(.system(size: 14, weight: .bold))
                                                .lineLimit(2)
                                            Spacer()
                                        }
                                        HStack {
                                            Text("\(liveInfo["Type"]!) · \(liveInfo["ViewStr"]!)")
                                            Spacer()
                                        }
                                        .lineLimit(1)
                                        .font(.system(size: 11))
                                        .foregroundColor(.gray)
                                    }
                                })
                                .buttonBorderShape(.roundedRectangle(radius: 14))
                            }
                        } else if dynamics[i]["Type"]! as! BiliDynamicType == .forward {
                            if let origData = dynamics[i]["Forward"] as? [String: Any?]? {
                                if let orig = origData {
                                    NavigationLink(destination: { DynamicDetailView(dynamicDetails: orig) }, label: {
                                        VStack {
                                            if orig["WithText"]! as! String != "" {
                                                HStack {
                                                    LinkDetectText(inputURL: Binding<String>(get: {
                                                        orig["WithText"]! as! String
                                                    }, set: { _ in }))
                                                    .font(.system(size: 16))
                                                    .lineLimit(5)
                                                    Spacer()
                                                }
                                            }
                                            if orig["Type"]! as! BiliDynamicType == .draw {
                                                if let draws = orig["Draws"] as? [[String: String]] {
                                                    #if !os(watchOS)
                                                    LazyVGrid(columns: [GridItem(.fixed((UIScreen.main.bounds.width - 50) / 3)), GridItem(.fixed((UIScreen.main.bounds.width - 50) / 3)), GridItem(.fixed((UIScreen.main.bounds.width - 50) / 3))]) {
                                                        ForEach(0..<draws.count, id: \.self) { j in
                                                            VStack {
                                                                NavigationLink(destination: { ImageViewerView(url: draws[j]["Src"]!) }) {
                                                                    WebImage(url: URL(string: draws[j]["Src"]!), options: [.progressiveLoad])
                                                                        .resizable()
                                                                        .scaledToFit()
                                                                        .cornerRadius(5)
                                                                }
                                                            }
                                                        }
                                                    }
                                                    #else
                                                    LazyVGrid(columns: [GridItem(.fixed(50)), GridItem(.fixed(50)), GridItem(.fixed(50))]) {
                                                        ForEach(0..<draws.count, id: \.self) { j in
                                                            if isDynamicImagePresented[i].count > j {
                                                                WebImage(url: URL(string: draws[j]["Src"]! + "@60w_40h"), options: [.progressiveLoad])
                                                                    .cornerRadius(5)
                                                                    .onTapGesture {
                                                                        isDynamicImagePresented[i][j] = true
                                                                    }
                                                                    .navigationDestination(isPresented: $isDynamicImagePresented[i][j]) {
                                                                        ImageViewerView(url: draws[j]["Src"]!)
                                                                    }
                                                            }
                                                        }
                                                    }
                                                    #endif
                                                }
                                            } else if orig["Type"]! as! BiliDynamicType == .video {
                                                if let archive = orig["Archive"] as? [String: String] {
                                                    VideoCard(archive)
                                                        .disabled(true)
                                                }
                                            } else if orig["Type"]! as! BiliDynamicType == .live {
                                                if let liveInfo = orig["Live"] as? [String: String] {
                                                    NavigationLink(destination: { LiveDetailView(liveDetails: liveInfo) }, label: {
                                                        VStack {
                                                            HStack {
                                                                WebImage(url: URL(string: liveInfo["Cover"]! + "@50w")!, options: [.progressiveLoad, .scaleDownLargeImages])
                                                                    .placeholder {
                                                                        RoundedRectangle(cornerRadius: 7)
                                                                            .frame(width: 50)
                                                                            .foregroundColor(Color(hex: 0x3D3D3D))
                                                                            .redacted(reason: .placeholder)
                                                                    }
                                                                    .cornerRadius(7)
                                                                Text(liveInfo["Title"]!)
                                                                    .font(.system(size: 14, weight: .bold))
                                                                    .lineLimit(2)
                                                                Spacer()
                                                            }
                                                            HStack {
                                                                Text("\(liveInfo["Type"]!) · \(liveInfo["ViewStr"]!)")
                                                                Spacer()
                                                            }
                                                            .lineLimit(1)
                                                            .font(.system(size: 11))
                                                            .foregroundColor(.gray)
                                                        }
                                                    })
                                                    .buttonBorderShape(.roundedRectangle(radius: 14))
                                                    .disabled(true)
                                                }
                                            }
                                        }
                                    })
                                    .buttonBorderShape(.roundedRectangle(radius: 14))
                                }
                            }
                        }
                        Divider()
                    }
                    #endif
                }
            }
            Section {
                #if os(watchOS)
                // watchLoadingCardUI：加载中显示和「稿件」列表同款的系统加载卡
                if isLoadingNew {
                    WatchLoadingCard()
                } else {
                    Button(action: {
                        ContinueLoadDynamic()
                    }, label: {
                        if isDynamicAllLoaded {
                            Text("已全部加载")
                                .font(.system(size: 18, weight: .bold))
                        } else {
                            Text("Home.more")
                                .font(.system(size: 18, weight: .bold))
                        }
                    })
                    .buttonStyle(.borderedProminent)
                    .disabled(isDynamicAllLoaded)
                }
                #else
                Button(action: {
                    ContinueLoadDynamic()
                }, label: {
                    if isLoadingNew {
                        ProgressView()
                    } else if isDynamicAllLoaded {
                        Text("已全部加载")
                            .font(.system(size: 18, weight: .bold))
                    } else {
                        Text("Home.more")
                            .font(.system(size: 18, weight: .bold))
                    }
                })
                .buttonStyle(.borderedProminent)
                .disabled(isLoadingNew || isDynamicAllLoaded)
                #endif
            }
        }
        .navigationTitle("Moments")
        .navigationBarTitleDisplayMode(.large)
        .refreshable {
            lastDynamicID = ""
            dynamics.removeAll()
            isDynamicAllLoaded = false
            isLoadingNew = false
            ContinueLoadDynamic()
        }
        .onAppear {
            if !isLoaded {
                ContinueLoadDynamic()
                isLoaded = true
            }
        }
    }
    
    func ContinueLoadDynamic(retried: Bool = false) {
        guard !isLoadingNew else { return }
        isLoadingNew = true
        var cookie = "SESSDATA=\(sessdata)"
        if !globalBuvid3.isEmpty {
            cookie += "; buvid3=\(globalBuvid3)"
        }
        if !globalBuvid4.isEmpty {
            cookie += "; buvid4=\(globalBuvid4)"
        }
        let headers: HTTPHeaders = [
            "cookie": cookie,
            "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36",
            "Referer": "https://space.bilibili.com/\(uid)/dynamic"
        ]
        let offsetPart = lastDynamicID.isEmpty ? "" : "&offset=\(lastDynamicID)"
        autoRetryRequestApi("https://api.bilibili.com/x/polymer/web-dynamic/v1/feed/space?host_mid=\(uid)\(offsetPart)&timezone_offset=-480&features=itemOpusStyle,listOnlyfans,opusBigCover,onlyfansVote,decorationCard,onlyfansAssetsV2,forwardListHidden,ugcDelete", headers: headers) { respJson, isSuccess in
            if isSuccess {
                if !CheckBApiError(from: respJson) {
                    isLoadingNew = false
                    tipWithText("动态加载失败，请稍后重试", symbol: "xmark.circle.fill")
                    return
                }
                let items = respJson["data"]["items"]
                var itemForCount = 0
                for item in items {
                    #if os(watchOS)
                    isDynamicImagePresented.append([])
                    #endif
                    var dynamicItem = [String: Any?]()
                    dynamicItem["WithText"] = { () -> String in
                            let desc = item.1["modules"]["module_dynamic"]["desc"]["text"].string ?? ""
                            if !desc.isEmpty { return desc }
                            // 新版图文（OPUS）动态的正文不在 desc.text，而在 major.opus.summary.text；
                            // 只读 desc 的话进动态详情会一个字都看不到
                            let opus = item.1["modules"]["module_dynamic"]["major"]["opus"]
                            let summary = opus["summary"]["text"].string ?? ""
                            if !summary.isEmpty { return summary }
                            if !(opus["title"].string ?? "").isEmpty { return opus["title"].string ?? "" }
                            // 专栏动态：正文在 major.article 的 title / desc
                            let article = item.1["modules"]["module_dynamic"]["major"]["article"]
                            let articleTitle = article["title"].string ?? ""
                            let articleDesc = article["desc"].string ?? ""
                            if !articleTitle.isEmpty || !articleDesc.isEmpty {
                                return [articleTitle, articleDesc].filter { !$0.isEmpty }.joined(separator: "\n")
                            }
                            return ""
                        }()
                    dynamicItem["Type"] = BiliDynamicType(rawValue: item.1["type"].string ?? "DYNAMIC_TYPE_WORD") ?? .text
                    dynamicItem["Draws"] = { () -> [[String: String]]? in
                            var dTmp = [[String: String]]()
                            for draw in item.1["modules"]["module_dynamic"]["major"]["draw"]["items"] {
                                let src = draw.1["src"].string ?? ""
                                if !src.isEmpty {
                                    #if os(watchOS)
                                    isDynamicImagePresented[itemForCount].append(false)
                                    #endif
                                    dTmp.append(["Src": src])
                                }
                            }
                            if dTmp.isEmpty {
                                // 图文（OPUS）动态的图片在 major.opus.pics，不在 draw.items
                                for pic in item.1["modules"]["module_dynamic"]["major"]["opus"]["pics"] {
                                    let src = pic.1["url"].string ?? ""
                                    if !src.isEmpty {
                                        #if os(watchOS)
                                        isDynamicImagePresented[itemForCount].append(false)
                                        #endif
                                        dTmp.append(["Src": src])
                                    }
                                }
                            }
                            if dTmp.isEmpty {
                                // 专栏动态的图在 major.article.covers（纯字符串数组）
                                for cover in item.1["modules"]["module_dynamic"]["major"]["article"]["covers"] {
                                    let src = cover.1.string ?? ""
                                    if !src.isEmpty {
                                        #if os(watchOS)
                                        isDynamicImagePresented[itemForCount].append(false)
                                        #endif
                                        dTmp.append(["Src": src])
                                    }
                                }
                            }
                            return dTmp.isEmpty ? nil : dTmp
                        }()
                    dynamicItem["Archive"] = { () -> [String: String]? in
                            if BiliDynamicType(rawValue: item.1["type"].string ?? "DYNAMIC_TYPE_WORD") == .video {
                                let archive = item.1["modules"]["module_dynamic"]["major"]["archive"]
                                return ["Pic": archive["cover"].string ?? "", "Title": archive["title"].string ?? "", "BV": archive["bvid"].string ?? "", "UP": item.1["modules"]["module_author"]["name"].string ?? "", "View": archive["stat"]["play"].string ?? "-1", "Danmaku": archive["stat"]["danmaku"].string ?? "-1", "Duration": archive["duration_text"].string ?? ""]
                            } else {
                                return nil
                            }
                        }()
                    dynamicItem["Live"] = { () -> [String: String]? in
                            if BiliDynamicType(rawValue: item.1["type"].string ?? "DYNAMIC_TYPE_WORD") == .live {
                                do {
                                    let liveContentJson = try JSON(data: (item.1["modules"]["module_dynamic"]["major"]["live_rcmd"]["content"].string ?? "").data(using: .utf8) ?? Data())
                                    return ["Cover": liveContentJson["live_play_info"]["cover"].string ?? "", "Title": liveContentJson["live_play_info"]["title"].string ?? "", "ID": String(liveContentJson["live_play_info"]["room_id"].int ?? 0), "Type": liveContentJson["live_play_info"]["area_name"].string ?? "", "ViewStr": liveContentJson["live_play_info"]["watched_show"]["text_large"].string ?? "-1"]
                                } catch {
                                    return nil
                                }
                            } else {
                                return nil
                            }
                        }()
                    dynamicItem["Forward"] = { () -> [String: Any?]? in
                            if BiliDynamicType(rawValue: item.1["type"].string ?? "DYNAMIC_TYPE_WORD") == .forward {
                                let origData = item.1["orig"]
                                    var forwardDynamic = [String: Any?]()
                                    forwardDynamic["WithText"] = { () -> String in
                                        let desc = origData["modules"]["module_dynamic"]["desc"]["text"].string ?? ""
                                        if !desc.isEmpty { return desc }
                                        let opus = origData["modules"]["module_dynamic"]["major"]["opus"]
                                        let summary = opus["summary"]["text"].string ?? ""
                                        if !summary.isEmpty { return summary }
                                        if !(opus["title"].string ?? "").isEmpty { return opus["title"].string ?? "" }
                                        let article = origData["modules"]["module_dynamic"]["major"]["article"]
                                        let articleTitle = article["title"].string ?? ""
                                        let articleDesc = article["desc"].string ?? ""
                                        if !articleTitle.isEmpty || !articleDesc.isEmpty {
                                            return [articleTitle, articleDesc].filter { !$0.isEmpty }.joined(separator: "\n")
                                        }
                                        return ""
                                    }()
                                    forwardDynamic["Type"] = BiliDynamicType(rawValue: origData["type"].string ?? "DYNAMIC_TYPE_WORD") ?? .text
                                    forwardDynamic["Draws"] = { () -> [[String: String]]? in
                                        var dTmp = [[String: String]]()
                                        for draw in origData["modules"]["module_dynamic"]["major"]["draw"]["items"] {
                                            let src = draw.1["src"].string ?? ""
                                            if !src.isEmpty {
                                                #if os(watchOS)
                                                isDynamicImagePresented[itemForCount].append(false)
                                                #endif
                                                dTmp.append(["Src": src])
                                            }
                                        }
                                        if dTmp.isEmpty {
                                            for pic in origData["modules"]["module_dynamic"]["major"]["opus"]["pics"] {
                                                let src = pic.1["url"].string ?? ""
                                                if !src.isEmpty {
                                                    #if os(watchOS)
                                                    isDynamicImagePresented[itemForCount].append(false)
                                                    #endif
                                                    dTmp.append(["Src": src])
                                                }
                                            }
                                        }
                                        if dTmp.isEmpty {
                                            for cover in origData["modules"]["module_dynamic"]["major"]["article"]["covers"] {
                                                let src = cover.1.string ?? ""
                                                if !src.isEmpty {
                                                    #if os(watchOS)
                                                    isDynamicImagePresented[itemForCount].append(false)
                                                    #endif
                                                    dTmp.append(["Src": src])
                                                }
                                            }
                                        }
                                        return dTmp.isEmpty ? nil : dTmp
                                    }()
                                    forwardDynamic["Archive"] = { () -> [String: String]? in
                                        if BiliDynamicType(rawValue: origData["type"].string ?? "DYNAMIC_TYPE_WORD") == .video {
                                            let archive = origData["modules"]["module_dynamic"]["major"]["archive"]
                                            return ["Pic": archive["cover"].string ?? "", "Title": archive["title"].string ?? "", "BV": archive["bvid"].string ?? "", "UP": origData["modules"]["module_author"]["name"].string ?? "", "View": archive["stat"]["play"].string ?? "-1", "Danmaku": archive["stat"]["danmaku"].string ?? "-1", "Duration": archive["duration_text"].string ?? ""]
                                        } else {
                                            return nil
                                        }
                                    }()
                                    forwardDynamic["Live"] = { () -> [String: String]? in
                                        if BiliDynamicType(rawValue: origData["type"].string ?? "DYNAMIC_TYPE_WORD") == .live {
                                            do {
                                                let liveContentJson = try JSON(data: (origData["modules"]["module_dynamic"]["major"]["live_rcmd"]["content"].string ?? "").data(using: .utf8) ?? Data())
                                                return ["Cover": liveContentJson["live_play_info"]["cover"].string ?? "", "Title": liveContentJson["live_play_info"]["title"].string ?? "", "ID": String(liveContentJson["live_play_info"]["room_id"].int ?? 0), "Type": liveContentJson["live_play_info"]["area_name"].string ?? "", "ViewStr": liveContentJson["live_play_info"]["watched_show"]["text_large"].string ?? "-1"]
                                            } catch {
                                                return nil
                                            }
                                        } else {
                                            return nil
                                        }
                                    }()
                                    forwardDynamic["SenderPic"] = origData["modules"]["module_author"]["face"].string ?? ""
                                    forwardDynamic["SenderName"] = origData["modules"]["module_author"]["name"].string ?? ""
                                    forwardDynamic["SenderID"] = String(origData["modules"]["module_author"]["mid"].int ?? 0)
                                    forwardDynamic["SendTimeStr"] = origData["modules"]["module_author"]["pub_time"].string ?? "0000/00/00"
                                    forwardDynamic["SharedCount"] = String(origData["modules"]["module_stat"]["forward"]["count"].int ?? -1)
                                    forwardDynamic["LikedCount"] = String(origData["modules"]["module_stat"]["like"]["count"].int ?? -1)
                                    forwardDynamic["IsLiked"] = origData["modules"]["module_stat"]["like"]["status"].bool ?? false
                                    forwardDynamic["CommentCount"] = String(origData["modules"]["module_stat"]["comment"]["count"].int ?? -1)
                                    forwardDynamic["DynamicID"] = origData["id_str"].string ?? ""
                                    return forwardDynamic
                            } else {
                                return nil
                            }
                        }()
                    dynamicItem["SenderPic"] = item.1["modules"]["module_author"]["face"].string ?? ""
                    dynamicItem["SenderName"] = item.1["modules"]["module_author"]["name"].string ?? ""
                    dynamicItem["SenderID"] = String(item.1["modules"]["module_author"]["mid"].int ?? 0)
                    dynamicItem["SendTimeStr"] = item.1["modules"]["module_author"]["pub_time"].string ?? "0000/00/00"
                    dynamicItem["SharedCount"] = String(item.1["modules"]["module_stat"]["forward"]["count"].int ?? -1)
                    dynamicItem["LikedCount"] = String(item.1["modules"]["module_stat"]["like"]["count"].int ?? -1)
                    dynamicItem["IsLiked"] = item.1["modules"]["module_stat"]["like"]["status"].bool ?? false
                    dynamicItem["CommentCount"] = String(item.1["modules"]["module_stat"]["comment"]["count"].int ?? -1)
                    dynamicItem["DynamicID"] = item.1["id_str"].string ?? ""
                    dynamics.append(dynamicItem)
                    itemForCount += 1
                }
                if let nextOffset = respJson["data"]["offset"].string, !nextOffset.isEmpty {
                    lastDynamicID = nextOffset
                } else if let lastID = dynamics.last?["DynamicID"] as? String, !lastID.isEmpty {
                    lastDynamicID = lastID
                } else {
                    lastDynamicID = ""
                }
                if let hasMore = respJson["data"]["has_more"].bool {
                    isDynamicAllLoaded = !hasMore
                }
                if itemForCount == 0 {
                    if isDynamicAllLoaded {
                        tipWithText("没有更多动态了", symbol: "checkmark.circle.fill")
                    } else {
                        tipWithText("没有取到新动态，请稍后重试", symbol: "exclamationmark.circle.fill")
                    }
                }
                isLoadingNew = false
            } else if !retried {
                isLoadingNew = false
                ContinueLoadDynamic(retried: true)
            } else {
                isLoadingNew = false
                tipWithText("动态加载失败，请检查网络", symbol: "xmark.circle.fill")
            }
        }
    }
    @ViewBuilder
    func WatchFixedScroll(@ViewBuilder _ content: () -> some View) -> some View {
        #if os(watchOS)
        // 手表端不能用 List / Section 行来排动态卡片：watchOS 的 List 行只认一个可交互
        // 控件，封面 NavigationLink 会把同一行里点赞、评论的点击全部吃掉。
        // 这里改成纯 ScrollView 直排，卡片内每个控件都能独立响应。
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                content()
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        #else
        ScrollView {
            LazyVStack {
                content()
            }
            .padding()
        }
        #endif
    }
}

#if os(watchOS)
/// 手表端动态卡片：手机端动态的排版 + 系统 List 行的液态玻璃底
struct WatchDynamicCard: View {
    var dynamic: [String: Any?]

    @AppStorage("SESSDATA") private var sessdata = ""
    @AppStorage("bili_jct") private var biliJct = ""

    @State private var isLiked = false
    @State private var likedCount = -1
    @State private var isLikeRequesting = false
    @State private var isTextExpanded = false

    private var withText: String { dynamic["WithText"] as? String ?? "" }
    private var senderName: String { dynamic["SenderName"] as? String ?? "" }
    private var senderPic: String { dynamic["SenderPic"] as? String ?? "" }
    private var dynamicID: String { dynamic["DynamicID"] as? String ?? "" }
    private var archive: [String: String]? { dynamic["Archive"] as? [String: String] }
    private var draws: [[String: String]]? { dynamic["Draws"] as? [[String: String]] }
    private var forwardData: [String: Any?]? { dynamic["Forward"] as? [String: Any?] }
    /// 卡片最终展示的封面是不是「被转发的原动态」：是的话要在封面之上补一行 @原UP
    private var showsForwardSender: Bool {
        guard forwardData != nil else { return false }
        if archive != nil || draws != nil { return false }
        if (dynamic["Live"] as? [String: String]) != nil { return false }
        return true
    }

    private var publishedText: String {
        // pub_time 形如 "2026-12-12 20:37"，表盘上只留「12月12日」
        let rawTime = dynamic["SendTimeStr"] as? String ?? ""
        let datePart: String
        if let first = rawTime.split(separator: " ").first {
            datePart = String(first)
        } else {
            datePart = rawTime
        }
        let comps = datePart.split(separator: "-")
        if comps.count == 3, let month = Int(comps[1]), let day = Int(comps[2]) {
            return "\(month)月\(day)日"
        }
        return datePart
    }
    private var commentText: String {
        let count = Int(dynamic["CommentCount"] as? String ?? "-1") ?? -1
        return count < 0 ? "评论" : String(count).shorter()
    }
    private var likedText: String {
        likedCount < 0 ? "点赞" : String(likedCount).shorter()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                // 头像 + 名字可点：纯视频动态（没有正文）直接进视频详情，其余仍进动态详情
                NavigationLink(destination: { senderDestination }, label: {
                    HStack(spacing: 5) {
                        WebImage(url: URL(string: senderPic + "@40w"), options: [.progressiveLoad])
                            .placeholder {
                                Circle().foregroundColor(Color(hex: 0x3D3D3D))
                            }
                            .resizable()
                            .scaledToFill()
                            .frame(width: 18, height: 18)
                            .clipShape(Circle())
                        Text(senderName)
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                    }
                })
                .buttonStyle(.plain)
                Spacer()
                Text(publishedText)
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            if !withText.isEmpty {
                textView
            }
            if showsForwardSender, let forwardName = forwardData?["SenderName"] as? String, !forwardName.isEmpty {
                // 转发动态：下面的封面和标题都是原动态的，先在引用卡最上面写出原 UP（和手机端一致）
                Text("@\(forwardName)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Color(hex: 0x00A1D6))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            coverView
            if let forwardArchive = forwardData?["Archive"] as? [String: String],
               let forwardTitle = forwardArchive["Title"], !forwardTitle.isEmpty {
                BiliEmojiText(text: forwardTitle, fontSize: 12, lineLimit: 2, fontWeight: .regular)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let forwardDict = forwardData, let forwardText = forwardDict["WithText"] as? String, !forwardText.isEmpty {
                BiliEmojiText(text: forwardText, fontSize: 11, lineLimit: 2, fontWeight: .regular)
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            actionRow
            Divider()
                .padding(.top, 2)
        }
        .padding(.vertical, 1)
        .onAppear {
            if likedCount < 0 {
                isLiked = dynamic["IsLiked"] as? Bool ?? false
                likedCount = Int(dynamic["LikedCount"] as? String ?? "-1") ?? -1
            }
        }
    }

    /// 头像/名字点开哪一页：只有视频、没有任何正文的动态直接进视频详情页，
    /// 省掉一层「动态详情」；带文字的、转发 / 图文 / 直播动态照旧进动态详情
    @ViewBuilder
    private var senderDestination: some View {
        if let archive, withText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            VideoDetailView(videoDetails: archive)
        } else {
            DynamicDetailView(dynamicDetails: dynamic)
        }
    }

    /// 正文：表盘一行约 13 个汉字，默认只露 36 字（约 3 行）+ 末尾「…全文」，
    /// 点它就地把剩余文字展开，再点「收起」收回，全程不跳转页面
    @ViewBuilder
    private var textView: some View {
        if withText.count > 36 && !isTextExpanded {
            BiliEmojiText(text: String(withText.prefix(36)), fontSize: 13, lineLimit: 3, fontWeight: .regular,
                          trailingText: Text("…") + Text("全文").foregroundColor(Color(hex: 0xFB7299)))
                .lineLimit(3)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture {
                    withAnimation { isTextExpanded = true }
                }
        } else {
            VStack(alignment: .leading, spacing: 2) {
                BiliEmojiText(text: withText, fontSize: 13, fontWeight: .regular)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if withText.count > 36 {
                    // 展开后「收起」贴紧正文，别在中间留一截空
                    Text("收起")
                        .font(.system(size: 10))
                        .foregroundColor(Color(hex: 0xFB7299))
                        .padding(.top, -1)
                        .onTapGesture {
                            withAnimation { isTextExpanded = false }
                        }
                }
            }
        }
    }

    @ViewBuilder
    private var coverView: some View {
        if let archive {
            NavigationLink(destination: { VideoDetailView(videoDetails: archive) }, label: {
                coverImage(url: archive["Pic"] ?? "", stats: videoStats(for: archive), showPlay: true)
            })
            .buttonStyle(.plain)
        } else if let draws, let first = draws.first, let src = first["Src"] {
            NavigationLink(destination: { ImageViewerView(url: src) }, label: {
                coverImage(url: src, stats: draws.count > 1 ? ["\(draws.count) 图"] : [], showPlay: false)
            })
            .buttonStyle(.plain)
        } else if let live = dynamic["Live"] as? [String: String], let cover = live["Cover"] {
            NavigationLink(destination: { LiveDetailView(liveDetails: live) }, label: {
                coverImage(url: cover, stats: ["直播"], showPlay: false)
            })
            .buttonStyle(.plain)
        } else if let forwardArchive = forwardData?["Archive"] as? [String: String], !(forwardArchive["Pic"] ?? "").isEmpty {
            // 转发动态：封面、标题都在 Forward 里，取被转发的原视频封面
            NavigationLink(destination: { VideoDetailView(videoDetails: forwardArchive) }, label: {
                coverImage(url: forwardArchive["Pic"] ?? "", stats: videoStats(for: forwardArchive), showPlay: true)
            })
            .buttonStyle(.plain)
        } else if let forwardDraws = forwardData?["Draws"] as? [[String: String]], let first = forwardDraws.first, let src = first["Src"] {
            NavigationLink(destination: { ImageViewerView(url: src) }, label: {
                coverImage(url: src, stats: forwardDraws.count > 1 ? ["\(forwardDraws.count) 图"] : [], showPlay: false)
            })
            .buttonStyle(.plain)
        } else if let forwardLive = forwardData?["Live"] as? [String: String], let cover = forwardLive["Cover"] {
            NavigationLink(destination: { LiveDetailView(liveDetails: forwardLive) }, label: {
                coverImage(url: cover, stats: ["直播"], showPlay: false)
            })
            .buttonStyle(.plain)
        }
    }

    private func coverImage(url: String, stats: [String], showPlay: Bool) -> some View {
        WebImage(url: URL(string: url + "@320w_180h"), options: [.progressiveLoad, .scaleDownLargeImages])
            .placeholder {
                RoundedRectangle(cornerRadius: 12)
                    .foregroundColor(Color(hex: 0x3D3D3D))
                    .redacted(reason: .placeholder)
            }
            .resizable()
            .scaledToFill()
            .frame(maxWidth: .infinity)
            .frame(height: 96)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(alignment: .center) {
                if showPlay {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 26))
                        .foregroundColor(.white.opacity(0.92))
                }
            }
            .overlay(alignment: .bottomLeading) {
                if !stats.isEmpty {
                    HStack(spacing: 5) {
                        ForEach(stats.indices, id: \.self) { index in
                            Text(stats[index])
                        }
                    }
                    .font(.system(size: 9))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .foregroundColor(.white)
                    .shadow(color: Color.black.opacity(0.65), radius: 1.5, y: 0.5)
                    .padding(.horizontal, 6)
                    .padding(.bottom, 4)
                }
            }
    }

    private func videoStats(for archive: [String: String]) -> [String] {
        var stats = [String]()
        if let duration = archive["Duration"], !duration.isEmpty {
            stats.append(duration)
        }
        if let view = archive["View"], view != "-1", !view.isEmpty {
            stats.append(compactCount(view) + "播放")
        }
        if let danmaku = archive["Danmaku"], danmaku != "-1", !danmaku.isEmpty {
            stats.append(compactCount(danmaku) + "弹幕")
        }
        return stats
    }
    /// 接口有时直接给「12.3万」这种字符串，是纯数字才走 shorter()，避免误报错
    private func compactCount(_ raw: String) -> String {
        guard Int(raw) != nil else { return raw }
        return raw.shorter().replacingOccurrences(of: " ", with: "")
    }

    /// 评论按钮的外观：视频动态和普通动态共用，样式与原来一致
    private var commentLabel: some View {
        HStack(spacing: 2) {
            Image(systemName: "bubble.right")
                .frame(width: 16, height: 16)
            Text(commentText)
        }
        .font(.system(size: 11))
        .foregroundColor(.secondary)
        .padding(.vertical, 2)
        .padding(.horizontal, 2)
        .contentShape(Rectangle())
    }

    private var actionRow: some View {
        HStack(spacing: 14) {
            HStack(spacing: 2) {
                Image(systemName: isLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                    .frame(width: 16, height: 16)
                Text(likedText)
            }
            .font(.system(size: 11))
            .foregroundColor(isLiked ? Color(hex: 0xFB7299) : Color.secondary)
            .padding(.vertical, 2)
            .padding(.horizontal, 2)
            .contentShape(Rectangle())
            .onTapGesture {
                toggleLike()
            }
            if let archive, !(archive["BV"] ?? "").isEmpty {
                // 视频动态的评论区就是视频自己的评论区：直接进视频详情页的评论分页
                NavigationLink(destination: { VideoDetailView(videoDetails: archive, initialWatchPage: 2) }, label: {
                    commentLabel
                })
                .buttonStyle(.plain)
            } else {
                // 转发、图文、纯文字、直播动态：评论区属于这条动态本身，落在动态详情页的评论分页
                NavigationLink(destination: { DynamicDetailView(dynamicDetails: dynamic, initialPage: 2) }, label: {
                    commentLabel
                })
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 1)
    }

    private func toggleLike() {
        guard !isLikeRequesting else { return }
        guard !dynamicID.isEmpty else {
            tipWithText("这条动态没有 ID，无法点赞", symbol: "xmark.circle.fill")
            return
        }
        #if os(watchOS)
        WKInterfaceDevice.current().play(.click)
        #endif
        isLikeRequesting = true
        // 先就地生效：点心立刻变色、赞数立刻 ±1，请求只做后台校验，失败再回滚。
        // 以前等接口回来才改，手表上要走一两秒，震动和画面错位，看着像卡顿。
        let up = isLiked ? 2 : 1
        let previousLiked = isLiked
        let previousCount = likedCount
        withAnimation(.easeOut(duration: 0.12)) {
            if up == 1 {
                isLiked = true
                likedCount = max(likedCount, 0) + 1
            } else {
                isLiked = false
                likedCount = max(likedCount - 1, 0)
            }
        }
        var cookie = "SESSDATA=\(sessdata)"
        if !globalBuvid3.isEmpty {
            cookie += "; buvid3=\(globalBuvid3)"
        }
        if !globalBuvid4.isEmpty {
            cookie += "; buvid4=\(globalBuvid4)"
        }
        let headers: HTTPHeaders = [
            "cookie": cookie,
            "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36",
            "Referer": "https://t.bilibili.com/\(dynamicID)"
        ]
        AF.request("https://api.bilibili.com/x/dynamic/feed/dyn/thumb?csrf=\(biliJct)", method: .post, parameters: [
            "dyn_id_str": dynamicID,
            "up": up,
            "spmid": "333.1369.0.0",
            "from_spmid": "333.999.0.0"
        ], encoding: JSONEncoding.default, headers: headers).response { response in
            DispatchQueue.main.async {
                isLikeRequesting = false
                guard let data = response.data, let respJson = try? JSON(data: data), respJson["code"].int == 0 else {
                    // 界面已经先按成功的样子显示过了，失败才回滚
                    withAnimation(.easeOut(duration: 0.12)) {
                        isLiked = previousLiked
                        likedCount = previousCount
                    }
                    #if os(watchOS)
                    WKInterfaceDevice.current().play(.failure)
                    #endif
                    tipWithText("点赞失败，请重试", symbol: "xmark.circle.fill")
                    return
                }
            }
        }
    }
}
#endif


#if os(watchOS)
/// watchLoadingCardUI：整宽圆角卡 + 居中系统小圆点，
/// 和账号页「稿件」列表里那张系统加载卡保持同一副样子，
/// 不再把 ProgressView 塞进 .borderedProminent 按钮（表盘上是一块粉白凸起长条）。
struct WatchLoadingCard: View {
    var minHeight: CGFloat = 44
    var body: some View {
        HStack(spacing: 0) {
            Spacer()
            ProgressView()
                .progressViewStyle(.circular)
            Spacer()
        }
        .frame(maxWidth: .infinity, minHeight: minHeight)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
#endif
