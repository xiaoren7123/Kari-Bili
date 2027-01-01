//
//
//  RankingsView.swift
//  DarockBili
//
//  Created by memz233 on 2025/1/1.
//
//===----------------------------------------------------------------------===//
//
// This source file is part of the KariBili open source project
//
// Copyright (c) 2024 Darock Studio and the KariBili project authors
// Licensed under GNU General Public License v3
//
// See https://darock.top/LICENSE.txt for license information
//
//===----------------------------------------------------------------------===//

import SwiftUI
import Alamofire
import DarockFoundation

struct RankingsView: View {
    var body: some View {
        List {
            Section {
                NavigationLink(destination: { RankingCategoryListView(rid: 0) }, label: {
                    Label(title: {
                        Text("全站")
                    }, icon: {
                        Image(systemName: "sparkles.tv.fill")
                            .foregroundStyle(.accent)
                    })
                })
                NavigationLink(destination: { RankingCategoryListView(rid: 1) }, label: {
                    Label(title: {
                        Text("动画")
                    }, icon: {
                        Image(systemName: "play.square.fill")
                            .foregroundStyle(.purple)
                    })
                })
                NavigationLink(destination: { RankingCategoryListView(rid: 3) }, label: {
                    Label(title: {
                        Text("音乐")
                    }, icon: {
                        Image(systemName: "headphones")
                            .foregroundStyle(.blue)
                    })
                })
                NavigationLink(destination: { RankingCategoryListView(rid: 129) }, label: {
                    Label(title: {
                        Text("舞蹈")
                    }, icon: {
                        Image(systemName: "figure.barre")
                            .foregroundStyle(.red)
                    })
                })
                NavigationLink(destination: { RankingCategoryListView(rid: 4) }, label: {
                    Label(title: {
                        Text("游戏")
                    }, icon: {
                        Image(systemName: "gamecontroller.fill")
                            .foregroundStyle(.green)
                    })
                })
                NavigationLink(destination: { RankingCategoryListView(rid: 36) }, label: {
                    Label(title: {
                        Text("知识")
                    }, icon: {
                        Image(systemName: "lightbulb.fill")
                            .foregroundStyle(.orange)
                    })
                })
                NavigationLink(destination: { RankingCategoryListView(rid: 188) }, label: {
                    Label(title: {
                        Text("科技")
                    }, icon: {
                        Image(systemName: "camera.fill")
                            .foregroundStyle(.orange)
                    })
                })
                NavigationLink(destination: { RankingCategoryListView(rid: 234) }, label: {
                    Label(title: {
                        Text("运动")
                    }, icon: {
                        Image(systemName: "figure.run")
                            .foregroundStyle(.green)
                    })
                })
                NavigationLink(destination: { RankingCategoryListView(rid: 223) }, label: {
                    Label(title: {
                        Text("汽车")
                    }, icon: {
                        Image(systemName: "car.fill")
                            .foregroundStyle(.blue)
                    })
                })
                NavigationLink(destination: { RankingCategoryListView(rid: 160) }, label: {
                    Label(title: {
                        Text("生活")
                    }, icon: {
                        Image(systemName: "fish.fill")
                            .foregroundStyle(.yellow)
                    })
                })
                NavigationLink(destination: { RankingCategoryListView(rid: 211) }, label: {
                    Label(title: {
                        Text("美食")
                    }, icon: {
                        Image(systemName: "carrot.fill")
                            .foregroundStyle(.orange)
                    })
                })
                NavigationLink(destination: { RankingCategoryListView(rid: 217) }, label: {
                    Label(title: {
                        Text("动物圈")
                    }, icon: {
                        Image(systemName: "pawprint.fill")
                            .foregroundStyle(.pink)
                    })
                })
                NavigationLink(destination: { RankingCategoryListView(rid: 119) }, label: {
                    Label(title: {
                        Text("鬼畜")
                    }, icon: {
                        Image(systemName: "figure.roll")
                            .foregroundStyle(.blue)
                    })
                })
                NavigationLink(destination: { RankingCategoryListView(rid: 155) }, label: {
                    Label(title: {
                        Text("时尚")
                    }, icon: {
                        Image(systemName: "figure.wave")
                            .foregroundStyle(.pink)
                    })
                })
                NavigationLink(destination: { RankingCategoryListView(rid: 5) }, label: {
                    Label(title: {
                        Text("娱乐")
                    }, icon: {
                        Image(systemName: "flame.fill")
                            .foregroundStyle(.orange)
                    })
                })
                NavigationLink(destination: { RankingCategoryListView(rid: 181) }, label: {
                    Label(title: {
                        Text("影视")
                    }, icon: {
                        Image(systemName: "movieclapper.fill")
                            .foregroundStyle(.blue)
                    })
                })
                NavigationLink(destination: { RankingCategoryListView(rid: 177) }, label: {
                    Label(title: {
                        Text("纪录片")
                    }, icon: {
                        Image(systemName: "camera.shutter.button.fill")
                            .foregroundStyle(.blue)
                    })
                })
                NavigationLink(destination: { RankingCategoryListView(rid: 23) }, label: {
                    Label(title: {
                        Text("电影")
                    }, icon: {
                        Image(systemName: "sunglasses.fill")
                            .foregroundStyle(.green)
                    })
                })
                NavigationLink(destination: { RankingCategoryListView(rid: 11) }, label: {
                    Label(title: {
                        Text("电视剧")
                    }, icon: {
                        Image(systemName: "chair.lounge.fill")
                            .foregroundStyle(.orange)
                    })
                })
            } header: {
                Text("分区")
            }
        }
        #if !os(watchOS)
        .navigationTitle("排行榜")
        .navigationBarTitleDisplayMode(.large)
        #endif
    }
}

private struct RankingCategoryListView: View {
    var rid: Int
    @AppStorage("DedeUserID") private var dedeUserID = ""
    @AppStorage("DedeUserID__ckMd5") private var dedeUserID__ckMd5 = ""
    @AppStorage("SESSDATA") private var sessdata = ""
    @AppStorage("bili_jct") private var biliJct = ""
    @AppStorage("CachedBiliTicket") private var cachedBiliTicket = ""
    @State private var videos = [[String: String]]()
    @State private var isLoaded = false
    @State private var isRefreshing = false
    @State private var loadFailed = false
    @State private var retryCount = 0
    var body: some View {
        List {
            if loadFailed {
                VStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text("排行榜加载失败")
                    Button(action: {
                        loadFailed = false
                        retryCount = 0
                        loadRanking()
                    }, label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.clockwise")
                            Text("点此重试")
                        }
                    })
                }
                .font(.system(size: 12))
                .padding()
            } else if videos.isEmpty {
                ProgressView()
            } else {
                Section {
                    ForEach(0..<videos.count, id: \.self) { i in
                        VideoCard(videos[i])
                    }
                }
            }
        }
        .onAppear {
            if !isLoaded {
                loadRanking()
            }
        }
    }
    func loadRanking() {
        guard !isRefreshing else { return }
        isRefreshing = true
        let headers: HTTPHeaders = [
            "accept": "*/*",
            "accept-encoding": "gzip, deflate, br",
            "accept-language": "zh-CN,zh;q=0.9",
            // buvid3 必须稳定，随机生成会被服务端当异常客户端
            "cookie": { () -> String in
                var parts = ["SESSDATA=\(sessdata)"]
                parts.append("buvid3=\(globalBuvid3.isEmpty ? UuidInfoc.gen() : globalBuvid3)")
                if !globalBuvid4.isEmpty {
                    parts.append("buvid4=\(globalBuvid4)")
                }
                if !cachedBiliTicket.isEmpty {
                    parts.append("bili_ticket=\(cachedBiliTicket)")
                }
                return parts.joined(separator: "; ")
            }(),
            "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36",
            "Referer": "https://www.bilibili.com/v/popular/rank"
        ]
        biliWbiSign(paramEncoded: "rid=\(rid)&type=all".base64Encoded()) { signed in
            guard let signed = signed else {
                isRefreshing = false
                isLoaded = true
                loadFailed = true
                return
            }
            requestJSON("https://api.bilibili.com/x/web-interface/ranking/v2?\(signed)", headers: headers) { respJson, isSuccess in
                isRefreshing = false
                isLoaded = true
                if isSuccess, CheckBApiError(from: respJson, noTip: true) {
                    let data = respJson["data"]["list"]
                    var items = [[String: String]]()
                    items.reserveCapacity(data.count)
                    for videoInfo in data {
                        items.append(["Pic": videoInfo.1["pic"].string ?? "E", "Title": videoInfo.1["title"].string ?? "[加载失败]", "BV": videoInfo.1["bvid"].string ?? "E", "UP": videoInfo.1["owner"]["name"].string ?? "[加载失败]", "View": String(videoInfo.1["stat"]["view"].int ?? -1), "Danmaku": String(videoInfo.1["stat"]["danmaku"].int ?? -1)])
                    }
                    videos = items
                    loadFailed = false
                    retryCount = 0
                } else if retryCount < 2 {
                    retryCount += 1
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                        loadRanking()
                    }
                } else {
                    loadFailed = true
                }
            }
        }
    }
}
