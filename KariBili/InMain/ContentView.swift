//
//
//  ContentView.swift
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

var pIsAudioControllerAvailable = false
var pShouldPresentAudioController = false

struct ContentView: View {
    @AppStorage("IsNewFeatureTipped1") private var isNewFeatureTipped = false
    @AppStorage("IsReadTerms") private var isReadTerms = false
    @AppStorage("ShouldShowFunderList") private var shouldShowFunderList = {
//        #if DAROCK_ALT
//        true
//        #else
        false
//        #endif
    }()
    @AppStorage("DedeUserID") private var dedeUserID = ""
    @AppStorage("DedeUserID__ckMd5") private var dedeUserID__ckMd5 = ""
    @AppStorage("SESSDATA") private var sessdata = ""
    @AppStorage("bili_jct") private var biliJct = ""
    /// 初始分页在第一帧之前就定好（2 分钟内被系统重建回到离开前那页，否则钉「推荐」），
    /// 这样 TabView 不用等 onAppear 再改选中项，表冠第一帧就绑在列表上
    @State private var mainTabSelection: Int = ContentView.initialTabSelection()
    /// 手表端当前分页号，供各分页自己控制标题/工具栏显隐（共用一根导航栏）
    @AppStorage("WatchMainTab") private var watchMainTab = 1
    @State private var isTermsPresented = false
    @State private var userFaceUrl = ""
    @State private var isAudioControllerPresented = false
    @State private var audioPollTimer: Timer?
    @State private var isNewFeaturePresented = false
    @FocusState private var isSearchKeyboardFocused: Bool
    #if os(watchOS)
    /// 标题只保留一份、按当前分页即时切换，避免切换时旧标题延迟消失
    private var watchTabTitle: String {
        switch mainTabSelection {
        case 2:
            return String(localized: "About-me")
        case 3:
            return "排行榜"
        case 4:
            // 这页只有「已关注的 UP 主动态」：写全，别和 UP 主页那页的「动态」混淆
            return "已关注的UP主动态"
        default:
            return String(localized: "Home")
        }
    }
    #endif
    /// coldStartHomeTab：冷启动一律钉在「推荐」（第 1 页）。
    /// 以前 120 秒内会恢复离开前的分页：刚在「我的」页退出、马上再打开，
    /// App 就停在「我的」，可标题还是推荐页写进共用导航栏的「推荐」，
    /// 看起来就是「打开 App 不是推荐页」。
    static func initialTabSelection() -> Int {
        1
    }
    var body: some View {
        Group {
            if #available(iOS 18.0, watchOS 11.0, *) {
                mainTabView
            } else {
                compatibleMainTabView
            }
        }
        .accessibility(identifier: "MainTabView")
        #if os(watchOS)
        .navigationTitle(watchTabTitle)
        // 整根导航栏的标题是从这里写进去的：这里不声明 large，冷启动首帧系统就按默认的
        // 内联小标题画（小字「推荐」居中），碰一下滚动后才去读分页里那句 large 展开。
        // 显式声明 large 后，首帧就是顶端靠左的大字「推荐」
        .navigationBarTitleDisplayMode(.large)
        .onChange(of: mainTabSelection) {
            watchMainTab = mainTabSelection
            // 记住所在分页：被系统停掉重建时能回到原来那一页
            UserDefaults.standard.set(mainTabSelection, forKey: "LastMainTabSelection")
            UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: "LastMainTabSelectionAt")
        }
        .sheet(isPresented: $isAudioControllerPresented, content: { AudioControllerView() })
        .sheet(isPresented: $isNewFeaturePresented, onDismiss: {
            isNewFeatureTipped = true
        }, content: { NewFeaturesView() })
        #endif
        .sheet(isPresented: $isTermsPresented, onDismiss: {
            isReadTerms = true
        }, content: { TermsListView() })
        .sheet(isPresented: $shouldShowFunderList) {
            FunderListView()
        }
        .onAppear {
            #if os(watchOS)
            // 分页在第一帧之前就定好了，这里不再改选中项：
            // 以前冷启动要等 onAppear 之后才把 TabView 建出来（还再改一次分页），
            // 结果表冠没绑到列表上，第一次进推荐页必须点一下屏幕才能上下滑
            if watchMainTab != mainTabSelection {
                watchMainTab = mainTabSelection
            }
            UserDefaults.standard.set(mainTabSelection, forKey: "LastMainTabSelection")
            UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: "LastMainTabSelectionAt")
            if !isNewFeatureTipped {
                isNewFeaturePresented = true
            }
            if !isReadTerms {
                isTermsPresented = true
            }
            if audioPollTimer == nil {
                audioPollTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
                    if pShouldPresentAudioController {
                        pShouldPresentAudioController = false
                        isAudioControllerPresented = true
                    }
                }
            }
            #endif
        }
        .onAppear {
            updateBiliTicket(csrf: biliJct)
            if dedeUserID != "" {
                Task {
                    if let info = await BiliAPI.shared.userInfo() {
                        userFaceUrl = info.face
                    }
                }
            }
        }
    }

    @available(iOS 18.0, watchOS 11.0, *)
    @ViewBuilder
    var mainTabView: some View {
        TabView(selection: $mainTabSelection) {
            Tab("navbar.suggest", systemImage: "sparkles", value: 1) {
                MainView(mainTabSelection: $mainTabSelection)
                #if !os(watchOS)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            if dedeUserID != "" {
                                Button(action: {
                                    mainTabSelection = 2
                                }, label: {
                                    WebImage(url: URL(string: userFaceUrl))
                                        .resizable()
                                        .placeholder {
                                            Circle()
                                                .frame(width: 35, height: 35)
                                                .redacted(reason: .placeholder)
                                        }
                                        .frame(width: 35, height: 35)
                                        .clipShape(Circle())
                                })
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                #endif
            }
            Tab("navbar.my", systemImage: "person.fill", value: 2) {
                PersonAccountView()
            }
            Tab("排行榜", systemImage: "chart.bar.xaxis", value: 3) {
                RankingsView()
            }
            Tab("navbar.dynamic", systemImage: "rectangle.stack.fill", value: 4) {
                UserDynamicMainView()
            }
            #if !os(watchOS)
            Tab("搜索", systemImage: "magnifyingglass", value: 5, role: .search) {
                SearchMainView(isSearchKeyboardFocused: $isSearchKeyboardFocused)
            }
            #endif
        }
    }
    
    @ViewBuilder
    var compatibleMainTabView: some View {
        TabView(selection: $mainTabSelection.onUpdate { oldValue, newValue in
            if oldValue == newValue && newValue == 4 {
                isSearchKeyboardFocused = true
            }
        }) {
            MainView(mainTabSelection: $mainTabSelection)
            #if !os(watchOS)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        if dedeUserID != "" {
                            Button(action: {
                                mainTabSelection = 2
                            }, label: {
                                WebImage(url: URL(string: userFaceUrl))
                                    .resizable()
                                    .placeholder {
                                        Circle()
                                            .frame(width: 35, height: 35)
                                            .redacted(reason: .placeholder)
                                    }
                                    .frame(width: 35, height: 35)
                                    .clipShape(Circle())
                            })
                            .buttonStyle(.borderless)
                        }
                    }
                }
            #endif
            // 推荐页不单独包栈：详情页要盖在 TabView 之上（否则标签指示器会叠在详情页底部、还能横划切页）
                .tag(1)
                .tabItem {
                    Label("navbar.suggest", systemImage: "sparkles")
                }
            PersonAccountView()
                .tag(2)
                .tabItem {
                    Label("navbar.my", systemImage: "person.fill")
                }
            RankingsView()
                .tag(3)
                .tabItem {
                    Label("排行榜", systemImage: "chart.bar.xaxis")
                }
            UserDynamicMainView()
                .tag(4)
                .tabItem {
                    Label("navbar.dynamic", systemImage: "rectangle.stack.fill")
                }
            #if !os(watchOS)
            SearchMainView(isSearchKeyboardFocused: $isSearchKeyboardFocused)
                .tag(5)
                .tabItem {
                    Label("搜索", systemImage: "magnifyingglass")
                }
            #endif
        }
    }
}

struct TermsListView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("IsReadTerms") private var isReadTerms = false
    var body: some View {
        ScrollView {
            VStack {
                Text("""
                    在使用本 App 前，您需要先知晓以下信息：
                    · 本 App 由第三方开发者以及部分社区用户贡献，与哔哩哔哩无合作关系，哔哩哔哩是上海宽娱数码科技有限公司的商标。
                    · 本 App 并不是哔哩哔哩的替代品，我们建议您在能够使用官方客户端时尽量使用官方客户端。
                    · 本 App 均使用来源于网络的公开信息进行开发。
                    · 本 App 中和B站相关的功能完全免费
                    · 本 App 中所呈现的B站内容来自哔哩哔哩官方。
                    """)
                Button(action: {
                    isReadTerms = true
                    dismiss()
                }, label: {
                    Text("Home.understand")
                })
                .buttonStyle(.borderedProminent)
            }
            .scenePadding(.horizontal)
        }
    }
}
private struct FunderListView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ScrollView {
            VStack(alignment: .leading) {
                Text("您正在使用的咔哩喵哩测试通道由 Darock Community 的以下成员众筹支持")
                    .font(.system(size: 15))
                Text("已排序，贡献较大的已\(lustrousText("增辉"))")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Spacer()
                    .frame(height: 10)
                if let url = Bundle.main.url(forResource: "FunderList", withExtension: "txt"),
                   let content = try? String(contentsOf: url, encoding: .utf8) {
                    ForEach(content.components(separatedBy: .newlines), id: \.self) { name in
                        if name.hasSuffix("[Lustre]") {
                            lustrousText(String(name.dropLast("[Lustre]".count)))
                        } else {
                            Text(name)
                        }
                    }
                }
                Spacer()
                    .frame(height: 10)
                Text("在 TestFlight 提供测试的开发者账户需要每年付费，众筹全额用于续费开发者账户，Darock 不从中盈利。")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal)
        }
    }

    private func lustrousText(_ content: String) -> Text {
        Text("\(content)\(Image(systemName: "sparkle"))")
            .foregroundColor(.yellow)
    }
}

// MARK: - Watch Tab Navigation Isolation
// watchOS 的 TabView 会预建所有分页，而整个 App 共用 KariBiliApp 里那一层 NavigationStack，
// 各页的 navigationTitle / toolbar 会写进同一个导航栏互相覆盖（打开 App 时推荐页顶栏显示成「我的」）。
// 给每个分页各包一层 NavigationStack，让每页只显示自己的标题和按钮。
extension View {
    @ViewBuilder func watchTabNavigationStack() -> some View {
        #if os(watchOS)
        NavigationStack { self }
        #else
        self
        #endif
    }
}
