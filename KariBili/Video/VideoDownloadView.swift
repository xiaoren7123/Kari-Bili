//
//
//  VideoDownloadView.swift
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

struct VideoDownloadView: View {
    var bvid: String
    var videoDetails: [String: String]
    var isPaged = false
    public static var downloadLink: String?
    public static var downloadCID: Int64?
    @Environment(\.dismiss) private var dismiss
    @AppStorage("DedeUserID") private var dedeUserID = ""
    @AppStorage("DedeUserID__ckMd5") private var dedeUserID__ckMd5 = ""
    @AppStorage("SESSDATA") private var sessdata = ""
    @AppStorage("bili_jct") private var biliJct = ""
    @State private var isLoading = true
    @State private var isInitialized = false
    var body: some View {
        NavigationStack {
            List {
                if isLoading {
                    Text("Download.preloading...")
                        .bold()
                } else {
                    Section {
                        HStack {
                            Spacer()
                            Label("Download.task-created", systemImage: "checkmark.circle.fill")
                                .bold()
                            Spacer()
                        }
                    }
                    Section {
                        NavigationLink(destination: { DownloadingListView() }, label: {
                            HStack {
                                Text("Download.title")
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .opacity(0.65)
                            }
                        })
                    }
                }
            }
        }
        .onAppear {
            if isInitialized {
                return
            }
            isInitialized = true
            let apiHeaders: HTTPHeaders = [
                "cookie": "SESSDATA=\(sessdata); buvid3=\(globalBuvid3); buvid4=\(globalBuvid4)",
                "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
            ]
            let downloadHeaders: HTTPHeaders = [
                "accept": "text/html,application/xhtml+xml,application/xml;q=0.9,image/webp,image/apng,*/*;q=0.8,application/signed-exchange;v=b3;q=0.9",
                "accept-encoding": "gzip, deflate, br",
                "accept-language": "zh-CN,zh;q=0.9,en;q=0.8,en-GB;q=0.7,en-US;q=0.6",
                "cookie": "",
                "user-agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/84.0.4147.30 Safari/537.36 Edg/84.0.522.11",
                "sec-fetch-dest": "document",
                "sec-fetch-mode": "navigate",
                "sec-fetch-site": "none",
                "sec-fetch-user": "?1",
                "upgrade-insecure-requests": "1",
                "referer": "https://www.bilibili.com/"
            ]
            // 分 P 下载：详情页已经按选中的分 P 拿到了直链，直接把这份链接交给下载任务，
            // 不再重新请求 view 并退回第一 P 的 cid，避免解析到别的分 P 或等待期间静态值被覆盖
            let selectedLink = isPaged ? VideoDownloadView.downloadLink : nil
            let selectedCID = isPaged ? VideoDownloadView.downloadCID : nil
            VideoDownloadView.downloadLink = nil
            if let selectedLink, !selectedLink.isEmpty, let selectedCID, selectedCID > 0 {
                startDownload(urlString: selectedLink.replacingOccurrences(of: "\\u0026", with: "&"),
                              fileCID: selectedCID, headers: downloadHeaders)
                return
            }
            requestPlayURL(cid: selectedCID, apiHeaders: apiHeaders, downloadHeaders: downloadHeaders)
        }
    }
    /// 解析 cid 并取可下载的 mp4 直链。
    /// 保留原单 P 的逻辑；分 P 若没有拿到详情页的直链，则按选中 cid 重新取，
    /// 不再用字符串切 JSON，也不会退回第一 P。
    private func requestPlayURL(cid: Int64?, apiHeaders: HTTPHeaders, downloadHeaders: HTTPHeaders) {
        if let cid, cid > 0 {
            fetchPlayURL(cid: cid, apiHeaders: apiHeaders, downloadHeaders: downloadHeaders)
            return
        }
        requestJSON("https://api.bilibili.com/x/web-interface/view?bvid=\(bvid)", headers: apiHeaders) { respJson, isSuccess in
            guard isSuccess, CheckBApiError(from: respJson) else { return }
            guard let cid = respJson["data"]["pages"][0]["cid"].int64, cid > 0 else { return }
            fetchPlayURL(cid: cid, apiHeaders: apiHeaders, downloadHeaders: downloadHeaders)
        }
    }
    private func fetchPlayURL(cid: Int64, apiHeaders: HTTPHeaders, downloadHeaders: HTTPHeaders) {
        requestJSON("https://api.bilibili.com/x/player/playurl?platform=html5&bvid=\(bvid)&cid=\(cid)", headers: apiHeaders) { respJson, isSuccess in
            guard isSuccess, CheckBApiError(from: respJson) else { return }
            guard let urlString = respJson["data"]["durl"][0]["url"].string, !urlString.isEmpty else { return }
            startDownload(urlString: urlString.replacingOccurrences(of: "\\u0026", with: "&"),
                          fileCID: isPaged ? cid : nil, headers: downloadHeaders)
        }
    }
    private func startDownload(urlString: String, fileCID: Int64?, headers: HTTPHeaders) {
        let cidPart = isPaged ? String(fileCID ?? 0) : ""
        let expectedName = "\(bvid)\(cidPart)"
        let documentsURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let fileURL = documentsURL.appendingPathComponent("dlds/\(expectedName).mp4")
        isLoading = false
        downloadingProgressDataList.append((.init(), false))
        let currentDownloadingIndex = downloadingProgressDataList.count - 1
        // 记录下载源，失败重试时即使系统没有给出 resumeData，也可以按原直链重新下载到正确目录
        let source = DownloadRetrySource(
            url: urlString,
            headers: headers,
            destinationPath: fileURL.path,
            details: videoDetails,
            setKey: expectedName
        )
        downloadRetrySources[currentDownloadingIndex] = source
        downloadAutoRetryCounts.removeValue(forKey: currentDownloadingIndex)
        var resumeDetails = videoDetails
        resumeDetails["SetKey"] = expectedName
        downloadResumeDatas[currentDownloadingIndex] = resumeDetails
        beginOrRetryVideoDownload(index: currentDownloadingIndex, source: source)
    }
}
