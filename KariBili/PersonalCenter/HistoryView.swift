//
//
//  HistoryView.swift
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
import MobileCoreServices

struct HistoryItem: Identifiable {
    var id = UUID()
    var type: String
    var title: String
    var pic: String = ""
    var up: String = ""
    var bv: String = ""
    var device: Int = 0
    var view: Int = 0
    var danmaku: Int = 0
    var viewTime: Int64 = 0
    var bangumi: BangumiData?

    var cardDict: [String: String] {
        [
            "Pic": pic,
            "Title": title,
            "UP": up,
            "Device": String(device),
            "BV": bv,
            "View": String(view),
            "Danmaku": String(danmaku),
            "ViewTime": String(viewTime)
        ]
    }

    var cacheDict: [String: Any] {
        var dic: [String: Any] = [
            "type": type,
            "title": title,
            "pic": pic,
            "up": up,
            "bv": bv,
            "device": device,
            "view": view,
            "danmaku": danmaku,
            "viewTime": viewTime
        ]
        if let bangumi = bangumi {
            dic["bangumi"] = [
                "mediaId": bangumi.mediaId,
                "seasonId": bangumi.seasonId,
                "title": bangumi.title,
                "originalTitle": bangumi.originalTitle,
                "cover": bangumi.cover
            ]
        }
        return dic
    }

    static func fromCache(_ dic: [String: Any]) -> HistoryItem? {
        guard let type = dic["type"] as? String else { return nil }
        var item = HistoryItem(type: type, title: dic["title"] as? String ?? "")
        item.pic = dic["pic"] as? String ?? ""
        item.up = dic["up"] as? String ?? ""
        item.bv = dic["bv"] as? String ?? ""
        item.device = (dic["device"] as? NSNumber)?.intValue ?? 0
        item.view = (dic["view"] as? NSNumber)?.intValue ?? 0
        item.danmaku = (dic["danmaku"] as? NSNumber)?.intValue ?? 0
        item.viewTime = (dic["viewTime"] as? NSNumber)?.int64Value ?? 0
        if let bangumiDic = dic["bangumi"] as? [String: Any] {
            item.bangumi = BangumiData(
                mediaId: (bangumiDic["mediaId"] as? NSNumber)?.int64Value ?? 0,
                seasonId: (bangumiDic["seasonId"] as? NSNumber)?.int64Value ?? 0,
                title: bangumiDic["title"] as? String ?? "",
                originalTitle: bangumiDic["originalTitle"] as? String ?? "",
                cover: bangumiDic["cover"] as? String ?? ""
            )
        }
        return item
    }
}

enum HistoryCache {
    static let key = "KariBiliHistoryCache"

    static func save(_ items: [HistoryItem]) {
        let array = items.map { $0.cacheDict }
        if let data = try? JSONSerialization.data(withJSONObject: array) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func load() -> [HistoryItem] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let array = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
            return []
        }
        return array.compactMap { HistoryItem.fromCache($0) }
    }
}

struct HistoryView: View {
    @AppStorage("DedeUserID") private var dedeUserID = ""
    @AppStorage("DedeUserID__ckMd5") private var dedeUserID__ckMd5 = ""
    @AppStorage("SESSDATA") private var sessdata = ""
    @AppStorage("bili_jct") private var biliJct = ""
    @State private var histories = [HistoryItem]()
    @State private var isLoaded = false
    @State private var isRefreshing = false
    @State private var loadFailed = false
    @State private var isEmptyHistoryPresented = false
    @State private var selectedEmptyAction = 0
    @State private var isDoingEmpty = false
    @State private var searchInput = ""

    private var filteredHistories: [HistoryItem] {
        guard !searchInput.isEmpty else { return histories }
        return histories.filter { $0.title.contains(searchInput) }
    }

    private var userAgent: String {
        "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
    }

    var body: some View {
        List {
            Group {
                if filteredHistories.count != 0 {
                    ForEach(filteredHistories) { item in
                        if item.type == "archive" {
                            VideoCard(item.cardDict)
                                .swipeActions {
                                    Button(role: .destructive, action: {
                                        deleteHistory(item)
                                    }, label: {
                                        Image(systemName: "xmark.bin.fill")
                                    })
                                }
                        } else if item.type == "pgc", let bangumi = item.bangumi {
                            BangumiCard(bangumi)
                                .swipeActions {
                                    Button(role: .destructive, action: {
                                        deleteHistory(item)
                                    }, label: {
                                        Image(systemName: "xmark.bin.fill")
                                    })
                                }
                        }
                    }
                    if isRefreshing {
                        HStack(spacing: 4) {
                            Spacer(minLength: 0)
                            ProgressView()
                            Text("刷新中…")
                            Spacer(minLength: 0)
                        }
                        .font(.system(size: 11))
                    }
                } else {
                    if loadFailed {
                        VStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                            Text("历史记录加载失败")
                            Button(action: {
                                loadFailed = false
                                isLoaded = false
                                loadHistory(silent: false)
                            }, label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.clockwise")
                                    Text("点此重试")
                                }
                            })
                        }
                        .font(.system(size: 12))
                        .padding()
                    } else if !isLoaded {
                        ProgressView()
                    } else {
                        HStack {
                            Spacer(minLength: 0)
                            Image(systemName: "xmark.bin.fill")
                            Text("History.none")
                            Spacer(minLength: 0)
                        }
                        .padding()
                    }
                }
            }
            #if !os(watchOS)
            .onDrop(of: [UTType.data.identifier], isTargeted: nil) { items in
                playHaptic(sharpness: 0.05, intensity: 0.5)
                for item in items {
                    item.loadDataRepresentation(forTypeIdentifier: UTType.data.identifier) { (data, _) in
                        if let data = data, let dict = try? NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(data) as? [String: String] {
                            if dict["BV"] != nil {
                                var historyItem = HistoryItem(type: "archive", title: dict["Title"] ?? "")
                                historyItem.pic = dict["Pic"] ?? ""
                                historyItem.up = dict["UP"] ?? ""
                                historyItem.bv = dict["BV"] ?? ""
                                historyItem.device = Int(dict["Device"] ?? "") ?? 0
                                historyItem.view = Int(dict["View"] ?? "") ?? 0
                                historyItem.danmaku = Int(dict["Danmaku"] ?? "") ?? 0
                                historyItem.viewTime = Int64(Date.now.timeStamp)
                                DispatchQueue.main.async {
                                    histories.insert(historyItem, at: 0)
                                }
                                let headers: HTTPHeaders = [
                                    "cookie": "SESSDATA=\(sessdata)",
                                    "User-Agent": userAgent
                                ]
                                AF.request("https://api.bilibili.com/x/click-interface/web/heartbeat", method: .post, parameters: ["bvid": dict["BV"]!, "mid": dedeUserID, "type": 3, "dt": 2, "play_type": 2, "csrf": biliJct], headers: headers).response { _ in }
                            }
                        }
                    }
                }
                return true
            }
            #endif
        }
        .searchable(text: $searchInput)
        .navigationTitle("历史记录")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if isLoaded {
                return
            }
            let cached = HistoryCache.load()
            if !cached.isEmpty {
                // 有上次的缓存就先秒开，再在后台静默刷新
                histories = cached
                isLoaded = true
                loadHistory(silent: true)
            } else {
                // 先让列表把首帧画出来，避免一进页面就卡住
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    loadHistory(silent: false)
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: {
                    isEmptyHistoryPresented = true
                }, label: {
                    Image(systemName: "arrow.up.trash.fill")
                })
                .sheet(isPresented: $isEmptyHistoryPresented, onDismiss: {

                }, content: {
                    NavigationStack {
                        List {
                            Section {
                                Button(action: {
                                    selectedEmptyAction = 0
                                }, label: {
                                    HStack {
                                        Text("上一小时")
                                            .foregroundStyle(Color.white)
                                        Spacer()
                                        if selectedEmptyAction == 0 {
                                            Image(systemName: "checkmark")
                                                .foregroundStyle(Color.blue)
                                        }
                                    }
                                })
                                Button(action: {
                                    selectedEmptyAction = 1
                                }, label: {
                                    HStack {
                                        Text("今天")
                                            .foregroundStyle(Color.white)
                                        Spacer()
                                        if selectedEmptyAction == 1 {
                                            Image(systemName: "checkmark")
                                                .foregroundStyle(Color.blue)
                                        }
                                    }
                                })
                                Button(action: {
                                    selectedEmptyAction = 2
                                }, label: {
                                    HStack {
                                        Text("昨天和今天")
                                            .foregroundStyle(Color.white)
                                        Spacer()
                                        if selectedEmptyAction == 2 {
                                            Image(systemName: "checkmark")
                                                .foregroundStyle(Color.blue)
                                        }
                                    }
                                })
                                Button(action: {
                                    selectedEmptyAction = 3
                                }, label: {
                                    HStack {
                                        Text("所有历史记录")
                                            .foregroundStyle(Color.white)
                                        Spacer()
                                        if selectedEmptyAction == 3 {
                                            Image(systemName: "checkmark")
                                                .foregroundStyle(Color.blue)
                                        }
                                    }
                                })
                            } header: {
                                Text("清除时间段")
                            }
                            Section {
                                Button(role: .destructive, action: {
                                    isDoingEmpty = true
                                    if selectedEmptyAction == 3 {
                                        let headers: HTTPHeaders = [
                                            "cookie": "SESSDATA=\(sessdata);",
                                            "User-Agent": userAgent
                                        ]
                                        AF.request("https://api.bilibili.com/x/v2/history/clear", method: .post, parameters: ["csrf": biliJct], headers: headers).response { _ in
                                            DispatchQueue.main.async {
                                                histories = []
                                                HistoryCache.save([])
                                                isEmptyHistoryPresented = false
                                            }
                                        }
                                    } else {
                                        let clearSec: Int
                                        if selectedEmptyAction == 0 {
                                            clearSec = 3600
                                        } else if selectedEmptyAction == 1 {
                                            clearSec = 86400
                                        } else if selectedEmptyAction == 2 {
                                            clearSec = 172800
                                        } else {
                                            clearSec = 0
                                        }
                                        let headers: HTTPHeaders = [
                                            "cookie": "SESSDATA=\(sessdata);",
                                            "User-Agent": userAgent
                                        ]
                                        let nowStamp = Int64(Date.now.timeStamp)
                                        for history in histories {
                                            if nowStamp - history.viewTime < Int64(clearSec) {
                                                let kid: String
                                                if history.type == "archive" {
                                                    kid = "archive_\(bv2av(bvid: history.bv))"
                                                } else {
                                                    kid = "pgc_\(history.bangumi?.seasonId ?? 0)"
                                                }
                                                AF.request("https://api.bilibili.com/x/v2/history/delete?kid=\(kid)&csrf=\(biliJct)", method: .post, headers: headers).response { _ in }
                                            } else {
                                                break
                                            }
                                        }
                                        histories = []
                                        HistoryCache.save([])
                                        isEmptyHistoryPresented = false
                                    }
                                }, label: {
                                    if !isDoingEmpty {
                                        Text("清除历史记录")
                                            .bold()
                                    } else {
                                        ProgressView()
                                    }
                                })
                                .disabled(isDoingEmpty)
                            }
                        }
                        .navigationTitle("清除历史记录")
                    }
                })
            }
        }
    }

    private func deleteHistory(_ item: HistoryItem) {
        let headers: HTTPHeaders = [
            "cookie": "SESSDATA=\(sessdata);",
            "User-Agent": userAgent
        ]
        let kid: String
        if item.type == "archive" {
            kid = "archive_\(bv2av(bvid: item.bv))"
        } else {
            kid = "pgc_\(item.bangumi?.seasonId ?? 0)"
        }
        AF.request("https://api.bilibili.com/x/v2/history/delete?kid=\(kid)&csrf=\(biliJct)", method: .post, headers: headers).response { _ in
            DispatchQueue.main.async {
                histories.removeAll { $0.id == item.id }
                HistoryCache.save(histories)
            }
        }
    }

    private func loadHistory(silent: Bool) {
        guard !isRefreshing else { return }
        isRefreshing = true
        let headers: HTTPHeaders = [
            "cookie": "SESSDATA=\(sessdata);",
            "User-Agent": userAgent
        ]
        // 12 秒还不回就当超时，别让页面一直转圈
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
            if isRefreshing {
                isRefreshing = false
                isLoaded = true
                if histories.isEmpty {
                    loadFailed = true
                }
            }
        }
        requestJSON("https://api.bilibili.com/x/v2/history", headers: headers) { respJson, isSuccess in
            DispatchQueue.main.async {
                let wasRefreshing = isRefreshing
                isRefreshing = false
                guard isSuccess, CheckBApiError(from: respJson, noTip: silent) else {
                    isLoaded = true
                    if histories.isEmpty && (wasRefreshing || !silent) {
                        loadFailed = true
                    }
                    return
                }
                loadFailed = false
                let datas = respJson["data"]
                if datas[0]["business"].string == nil {
                    histories = []
                    isLoaded = true
                    HistoryCache.save([])
                    return
                }
                var items = [HistoryItem]()
                items.reserveCapacity(datas.count)
                for data in datas {
                    let type = data.1["business"].string ?? "archive"
                    if type == "archive" {
                        var item = HistoryItem(type: type, title: data.1["title"].string ?? "[加载失败]")
                        item.pic = data.1["pic"].string ?? "E"
                        item.up = data.1["owner"]["name"].string ?? ""
                        item.device = data.1["device"].int ?? 0
                        item.bv = data.1["bvid"].string ?? ""
                        item.view = data.1["stat"]["view"].int ?? 0
                        item.danmaku = data.1["stat"]["danmaku"].int ?? 0
                        item.viewTime = data.1["view_at"].int64 ?? 0
                        items.append(item)
                    } else if type == "pgc" {
                        var item = HistoryItem(type: type, title: data.1["bangumi"]["long_title"].string ?? "[加载失败]")
                        item.pic = data.1["bangumi"]["cover"].string ?? "E"
                        item.viewTime = data.1["view_at"].int64 ?? 0
                        item.bangumi = BangumiData(
                            mediaId: data.1["bangumi"]["ep_id"].int64 ?? 0,
                            seasonId: data.1["bangumi"]["season"]["season_id"].int64 ?? 0,
                            title: data.1["bangumi"]["long_title"].string ?? "[加载失败]",
                            originalTitle: data.1["bangumi"]["season"]["title"].string ?? "[加载失败]",
                            cover: data.1["bangumi"]["cover"].string ?? "E"
                        )
                        items.append(item)
                    }
                }
                histories = items
                isLoaded = true
                HistoryCache.save(items)
            }
        }
    }
}

struct HistoryView_Previews: PreviewProvider {
    static var previews: some View {
        HistoryView()
    }
}
