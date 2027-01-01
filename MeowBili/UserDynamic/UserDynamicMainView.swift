//
//
//  UserDynamicMainView.swift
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
import Alamofire
import SwiftyJSON
import DarockFoundation
import SDWebImageSwiftUI

struct UserDynamicMainView: View {
    @AppStorage("DedeUserID") private var dedeUserID = ""
    @AppStorage("DedeUserID__ckMd5") private var dedeUserID__ckMd5 = ""
    @AppStorage("SESSDATA") private var sessdata = ""
    @AppStorage("bili_jct") private var biliJct = ""
    @AppStorage("WatchMainTab") private var watchMainTab = 1
    @State private var dynamics = [[String: Any?]]()
    @State private var isSenderDetailsPresented = [Bool]()
    @State private var isLoaded = false
    @State private var nextLoadPage = 1
    @State private var lastDynamicID = ""
    @State private var isLoadingNew = false
    @State private var isDynamicSendPresented = false
    #if os(watchOS)
    @State private var isDynamicImagePresented = [[Bool]]()
    #endif
    var body: some View {
        if sessdata != "" {
            ScrollView {
                LazyVStack {
                    if dynamics.count != 0 {
                        #if !os(watchOS)
                        Button(action: {
                            isDynamicSendPresented = true
                        }, label: {
                            Label("发送动态", systemImage: "square.and.pencil")
                        })
                        .buttonStyle(.borderedProminent)
                        #endif
                        ForEach(0..<dynamics.count, id: \.self) { i in
                            #if os(watchOS)
                            // watchDynamicCardLayout：和 UP 主「动态」页同一套卡片
                            // （视频/直播封面、正文、点赞评论行、卡片间分隔线都由卡片自己画）
                            WatchDynamicCard(dynamic: dynamics[i])
                                .frame(maxWidth: .infinity, alignment: .leading)
                            #else
                            VStack {
                                HStack {
                                    NavigationLink(destination: { UserDetailView(uid: dynamics[i]["SenderID"]! as! String) }, label: {
                                        HStack {
                                            WebImage(url: URL(string: dynamics[i]["SenderPic"]! as! String + "@60w"))
                                                .resizable()
                                                .scaledToFit()
                                                .frame(width: 30, height: 30)
                                                .clipShape(Circle())
                                            VStack {
                                                HStack {
                                                    Text(dynamics[i]["SenderName"]! as! String)
                                                        .font(.system(size: 14, weight: .bold))
                                                        .lineLimit(1)
                                                    Spacer()
                                                }
                                                HStack {
                                                    Text(dynamics[i]["SendTimeStr"]! as! String + { () -> String in
                                                        switch dynamics[i]["Type"]! as! BiliDynamicType {
                                                        case .draw, .text:
                                                            return ""
                                                        case .video:
                                                            return " · 投稿了视频"
                                                        case .live:
                                                            return "直播了"
                                                        case .forward:
                                                            return " · 转发动态"
                                                        case .article:
                                                            return " · 投稿了专栏"
                                                        }
                                                    }())
                                                    .font(.system(size: 10))
                                                    .foregroundColor(.gray)
                                                    .lineLimit(1)
                                                    Spacer()
                                                }
                                            }
                                        }
                                        .contentShape(Rectangle())
                                    })
                                    .buttonStyle(.plain)
                                    Spacer()
                                }
                                if dynamics[i]["WithText"]! as! String != "" {
                                    NavigationLink(destination: { DynamicDetailView(dynamicDetails: dynamics[i]) }, label: {
                                        HStack {
                                            LinkDetectText(inputURL: Binding<String>(get: {
                                                dynamics[i]["WithText"]! as! String
                                            }, set: { _ in }))
                                            .font(.system(size: 16))
                                            .lineLimit(10)
                                            Spacer()
                                        }
                                    })
                                    .buttonStyle(.plain)
                                }
                                if dynamics[i]["Draws"] != nil {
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
                                } else if dynamics[i]["Archive"] != nil {
                                    if let archive = dynamics[i]["Archive"] as? [String: String] {
                                        VideoCard(archive)
                                    }
                                } else if dynamics[i]["Live"] != nil {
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
                                        .wrapIf({ if #available(iOS 26.0, watchOS 26.0, *) { true } else { false } }()) { content in
                                            if #available(iOS 26.0, watchOS 26.0, *) {
                                                content
                                                    .buttonStyle(.glass)
                                            }
                                        }
                                        .buttonBorderShape(.roundedRectangle(radius: 14))
                                    }
                                } else if dynamics[i]["Type"]! as! BiliDynamicType == .forward {
                                    if let origData = dynamics[i]["Forward"] as? [String: Any?]? {
                                        if let orig = origData {
                                            NavigationLink(destination: { DynamicDetailView(dynamicDetails: orig) }, label: {
                                                VStack {
                                                    HStack {
                                                        WebImage(url: URL(string: dynamics[i]["SenderPic"]! as! String + "@60w"))
                                                            .resizable()
                                                            .scaledToFit()
                                                            .frame(width: 30, height: 30)
                                                            .clipShape(Circle())
                                                        VStack {
                                                            HStack {
                                                                Text(orig["SenderName"]! as! String)
                                                                    .font(.system(size: 14, weight: .bold))
                                                                    .lineLimit(1)
                                                                Spacer()
                                                            }
                                                            HStack {
                                                                Text(orig["SendTimeStr"]! as! String + { () -> String in
                                                                    switch orig["Type"]! as! BiliDynamicType {
                                                                    case .draw, .text:
                                                                        return ""
                                                                    case .video:
                                                                        return "投稿了视频"
                                                                    case .live:
                                                                        return "直播了"
                                                                    case .forward:
                                                                        return "转发动态"
                                                                    case .article:
                                                                        return "投稿了专栏"
                                                                    }
                                                                }())
                                                                .font(.system(size: 10))
                                                                .foregroundColor(.gray)
                                                                .lineLimit(1)
                                                                Spacer()
                                                            }
                                                        }
                                                        Spacer()
                                                    }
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
                                                    if orig["Draws"] != nil {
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
                                                    } else if orig["Archive"] != nil {
                                                        if let archive = orig["Archive"] as? [String: String] {
                                                            VideoCard(archive)
                                                                .disabled(true)
                                                        }
                                                    } else if orig["Live"] != nil {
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
                                                            .wrapIf({ if #available(iOS 26.0, watchOS 26.0, *) { true } else { false } }()) { content in
                                                                if #available(iOS 26.0, watchOS 26.0, *) {
                                                                    content
                                                                        .buttonStyle(.glass)
                                                                }
                                                            }
                                                            .buttonBorderShape(.roundedRectangle(radius: 14))
                                                            .disabled(true)
                                                        }
                                                    }
                                                }
                                            })
                                            .wrapIf({ if #available(iOS 26.0, watchOS 26.0, *) { true } else { false } }()) { content in
                                                if #available(iOS 26.0, watchOS 26.0, *) {
                                                    content
                                                        .buttonStyle(.glass)
                                                }
                                            }
                                            .buttonBorderShape(.roundedRectangle(radius: 14))
                                        }
                                    }
                                }
                                Divider()
                            }
                            #endif
                        }
                        #if os(watchOS)
                        // watchLoadingCardUI：加载中显示和「稿件」列表同款的系统加载卡
                        if isLoadingNew {
                            WatchLoadingCard()
                        } else {
                            Button(action: {
                                ContinueLoadDynamic()
                            }, label: {
                                Text("Home.more")
                                    .font(.system(size: 18, weight: .bold))
                            })
                            .buttonStyle(.borderedProminent)
                        }
                        #else
                        Button(action: {
                            ContinueLoadDynamic()
                        }, label: {
                            if !isLoadingNew {
                                Text("Home.more")
                                    .font(.system(size: 18, weight: .bold))
                            } else {
                                ProgressView()
                            }
                        })
                        .buttonStyle(.borderedProminent)
                        #endif
                    } else {
                        ProgressView()
                    }
                }
                #if !os(watchOS)
                .padding()
                #endif
            }
            #if !os(watchOS)
            .navigationTitle("Moments")
            .navigationBarTitleDisplayMode(.large)
            #endif
            .refreshable {
                lastDynamicID = ""
                dynamics.removeAll()
                ContinueLoadDynamic()
            }
            .sheet(isPresented: $isDynamicSendPresented, content: { DynamicSendView() })
            .onAppear {
                if !isLoaded {
                    ContinueLoadDynamic()
                    isLoaded = true
                }
            }
            #if os(watchOS)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if watchMainTab == 4 {
                        Button(action: {
                            lastDynamicID = ""
                            dynamics.removeAll()
                            ContinueLoadDynamic()
                        }, label: {
                            Image(systemName: "arrow.clockwise")
                                .foregroundColor(.accentColor)
                        })
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if watchMainTab == 4 {
                        NavigationLink(destination: { DynamicSendView() }, label: {
                            Image(systemName: "square.and.pencil")
                        })
                    }
                }
            }
            #endif
        } else {
            Text("Moments.requires-login")
            #if !os(watchOS)
                .navigationTitle("Moments")
            #endif
        }
    }
    
    func ContinueLoadDynamic() {
        let headers: HTTPHeaders = [
            "cookie": "SESSDATA=\(sessdata);",
            "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
        ]
        requestJSON("https://api.bilibili.com/x/polymer/web-dynamic/v1/feed/all?type=all\({ () -> String in if lastDynamicID != "" { return "&offset=\(lastDynamicID)"; } else { return ""; }; }())&page=\(nextLoadPage)", headers: headers) { respJson, isSuccess in
            if isSuccess {
                if !CheckBApiError(from: respJson) { return }
                let items = respJson["data"]["items"]
                var itemForCount = 0
                for item in items {
                    isSenderDetailsPresented.append(false)
                    #if os(watchOS)
                    isDynamicImagePresented.append([])
                    #endif
                    var dynamicItem = [String: Any?]()
                    dynamicItem["WithText"] = { () -> String in
                            let desc = item.1["modules"]["module_dynamic"]["desc"]["text"].string ?? ""
                            if !desc.isEmpty { return desc }
                            return item.1["modules"]["module_dynamic"]["major"]["opus"]["summary"]["text"].string ?? ""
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
                                // 图文（OPUS）动态的图片不在 draw.items，而在 major.opus.pics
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
                            let archive = item.1["modules"]["module_dynamic"]["major"]["archive"]
                            let bvid = archive["bvid"].string ?? ""
                            if bvid.isEmpty { return nil }
                            return ["Pic": archive["cover"].string ?? "", "Title": archive["title"].string ?? "", "BV": bvid, "UP": item.1["modules"]["module_author"]["name"].string ?? "", "View": archive["stat"]["play"].string ?? "-1", "Danmaku": archive["stat"]["danmaku"].string ?? "-1"]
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
                                        return origData["modules"]["module_dynamic"]["major"]["opus"]["summary"]["text"].string ?? ""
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
                                        return dTmp.isEmpty ? nil : dTmp
                                    }()
                                    forwardDynamic["Archive"] = { () -> [String: String]? in
                                        let archive = origData["modules"]["module_dynamic"]["major"]["archive"]
                                        let bvid = archive["bvid"].string ?? ""
                                        if bvid.isEmpty { return nil }
                                        return ["Pic": archive["cover"].string ?? "", "Title": archive["title"].string ?? "", "BV": bvid, "UP": origData["modules"]["module_author"]["name"].string ?? "", "View": archive["stat"]["play"].string ?? "-1", "Danmaku": archive["stat"]["danmaku"].string ?? "-1"]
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
                if let dynamicLast = dynamics.last {
                    lastDynamicID = dynamicLast["DynamicID"] as! String
                    nextLoadPage += 1
                }
                isLoadingNew = false
            }
        }
    }
}

enum BiliDynamicType: String {
    case forward = "DYNAMIC_TYPE_FORWARD" // 转发
    case video = "DYNAMIC_TYPE_AV" // 投稿视频
    case text = "DYNAMIC_TYPE_WORD" // 纯文本
    case draw = "DYNAMIC_TYPE_DRAW" // 带图
    case article = "DYNAMIC_TYPE_ARTICLE" // 专栏
    case live = "DYNAMIC_TYPE_LIVE_RCMD" // 直播开播
}

struct UserDynamicMainView_Previews: PreviewProvider {
    static var previews: some View {
        UserDynamicMainView()
    }
}
