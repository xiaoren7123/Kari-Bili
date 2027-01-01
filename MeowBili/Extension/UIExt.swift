//
//
//  UIExt.swift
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
import SwiftUI
import Dynamic
import DarockUI
import Alamofire
import Foundation
import DarockFoundation
import MobileCoreServices
import AuthenticationServices
import SDWebImageSwiftUI
#if os(watchOS)
import Cepheus
import WatchKit
#else
import WebKit
#endif

#if !os(watchOS)
@ViewBuilder
// VideoCardTapShape
func VideoCard(_ videoDetails: [String: String], onAppear: @escaping () -> Void = {}) -> some View {
    NavigationLink(destination: { VideoDetailView(videoDetails: videoDetails).onAppear { onAppear() } }, label: {
        VStack {
            HStack {
                WebImage(url: URL(string: videoDetails["Pic"]! + "@200w")!, options: [.progressiveLoad, .scaleDownLargeImages])
                    .placeholder {
                        RoundedRectangle(cornerRadius: 7)
                            .frame(width: 100, height: 60)
                            .foregroundColor(Color(hex: 0x3D3D3D))
                            .redacted(reason: .placeholder)
                    }
                    .resizable()
                    .scaledToFit()
                    .frame(width: 100)
                    .cornerRadius(7)
                Text(videoDetails["Title"]!)
                    .font(.system(size: 14, weight: .bold))
                    .lineLimit(4)
                    .multilineTextAlignment(.leading)
                Spacer()
            }
            HStack {
                Image(systemName: "play.circle")
                Text(videoDetails["View"]!.shorter())
                    .offset(x: -3)
                Image(systemName: "person")
                Text(videoDetails["UP"]!)
                    .offset(x: -3)
                Spacer()
            }
            .lineLimit(1)
            .font(.system(size: 11))
            .foregroundColor(.gray)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    })
    .buttonBorderShape(.roundedRectangle(radius: 14))
    .onDrag {
        if (UserDefaults.standard.object(forKey: "IsUseExtHaptic") as? Bool) ?? true {
            playHaptic(sharpness: 0.05, intensity: 0.5)
        }
        var cpdDetail = videoDetails
        cpdDetail.updateValue("archive", forKey: "Type")
        let itemData = try? NSKeyedArchiver.archivedData(withRootObject: cpdDetail, requiringSecureCoding: false)
        let provider = NSItemProvider(item: itemData as NSSecureCoding?, typeIdentifier: UTType.data.identifier)
        return provider
    }
    .onDrop(of: [UTType.data.identifier], isTargeted: nil) { items in
        if (UserDefaults.standard.object(forKey: "IsUseExtHaptic") as? Bool) ?? true {
            playHaptic(sharpness: 0.05, intensity: 0.5)
        }
        for item in items {
            item.loadDataRepresentation(forTypeIdentifier: UTType.data.identifier) { (data, _) in
                if let data = data, let dict = try? NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(data) as? [String: String] {
                    if let action = dict["VideoAction"] {
                        let headers: HTTPHeaders = [
                            "cookie": "SESSDATA=\(UserDefaults.standard.string(forKey: "SESSDATA") ?? ""); buvid3=\(globalBuvid3)",
                            "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
                        ]
                        let biliJct = UserDefaults.standard.string(forKey: "bili_jct") ?? ""
                        if action == "Like" {
                            AF.request("https://api.bilibili.com/x/web-interface/archive/like", method: .post, parameters: ["bvid": videoDetails["BV"]!, "like": 1, "eab_x": 2, "ramval": 0, "source": "web_normal", "ga": 1, "csrf": biliJct], headers: headers).response { _ in
                                if items.count == 1 {
                                    tipWithText("已点赞", symbol: "checkmark.circle.fill")
                                } else if item == items.last! {
                                    tipWithText("已完成\(items.count)项操作", symbol: "checkmark.circle.fill")
                                }
                            }
                        } else if action == "Coin" {
                            AF.request("https://api.bilibili.com/x/web-interface/coin/add", method: .post, parameters: ["bvid": videoDetails["BV"]!, "multiply": 1, "select_like": 0, "csrf": biliJct], headers: headers).response { _ in
                                if items.count == 1 {
                                    tipWithText("已投币", symbol: "checkmark.circle.fill")
                                } else if item == items.last! {
                                    tipWithText("已完成\(items.count)项操作", symbol: "checkmark.circle.fill")
                                }
                            }
                        } else if action == "Favorite" {
                            let avid = bv2av(bvid: videoDetails["BV"]!)
                            requestJSON("https://api.bilibili.com/x/v3/fav/folder/created/list-all?type=2&rid=\(avid)&up_mid=\(UserDefaults.standard.string(forKey: "DedeUserID") ?? "")", headers: headers) { respJson, isSuccess in
                                if isSuccess {
                                    if !CheckBApiError(from: respJson) { return }
                                    AF.request("https://api.bilibili.com/x/v3/fav/resource/deal", method: .post, parameters: ["rid": avid, "type": 2, "add_media_ids": respJson["data"]["list"][0]["id"].int ?? 0, "csrf": biliJct], headers: headers).response { _ in
                                        if items.count == 1 {
                                            tipWithText("已收藏", symbol: "checkmark.circle.fill")
                                        } else if item == items.last! {
                                            tipWithText("已完成\(items.count)项操作", symbol: "checkmark.circle.fill")
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        return true
    }
}

@ViewBuilder
func BangumiCard(_ bangumiData: BangumiData) -> some View {
    NavigationLink(destination: { BangumiDetailView(bangumiData: bangumiData) }, label: {
        VStack {
            HStack {
                WebImage(url: URL(string: bangumiData.cover + "@100w")!, options: [.progressiveLoad, .scaleDownLargeImages])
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
                Text(bangumiData.title)
                    .font(.system(size: 14, weight: .bold))
                    .lineLimit(2)
                Spacer()
            }
            HStack {
                if let score = bangumiData.score {
                    Image(systemName: "star.fill")
                    Text(score.score ~ 1)
                        .offset(x: -3)
                }
                if let style = bangumiData.style {
                    Image(systemName: "sparkles")
                    Text(style)
                        .lineLimit(1)
                        .offset(x: -3)
                }
                Spacer()
            }
            .lineLimit(1)
            .font(.system(size: 11))
            .foregroundColor(.gray)
        }
    })
    .buttonBorderShape(.roundedRectangle(radius: 14))
}

@ViewBuilder
func LiveCard(_ liveDetails: [String: String]) -> some View {
    NavigationLink(destination: { LiveDetailView(liveDetails: liveDetails) }, label: {
        VStack {
            HStack {
                WebImage(url: URL(string: liveDetails["Cover"]! + "@100w")!, options: [.progressiveLoad, .scaleDownLargeImages])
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
                Text(liveDetails["Title"]!)
                    .font(.system(size: 14, weight: .bold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer()
            }
            HStack {
                Image(systemName: "tag")
                Text(liveDetails["Type"]!)
                    .offset(x: -3)
                Spacer()
            }
            .lineLimit(1)
            .font(.system(size: 11))
            .foregroundColor(.gray)
        }
    })
    .buttonBorderShape(.roundedRectangle(radius: 14))
}

@ViewBuilder
func ArticleCard(_ article: [String: String]) -> some View {
    NavigationLink(destination: { ArticleView(cvid: article["CV"]!) }, label: {
        VStack {
            HStack {
                Text(article["Title"]!)
                    .font(.system(size: 16, weight: .bold))
                    .lineLimit(3)
                Spacer()
            }
            HStack {
                VStack {
                    Text(article["Summary"]!)
                        .font(.system(size: 14, weight: .bold))
                        .lineLimit(3)
                        .foregroundColor(.gray)
                    HStack {
                        Text(article["Type"]!)
                            .font(.system(size: 12))
                            .lineLimit(1)
                            .foregroundColor(.gray)
                        Label(article["View"]!, systemImage: "eye.fill")
                            .font(.system(size: 12))
                            .lineLimit(1)
                            .foregroundColor(.gray)
                        Label(article["Like"]!, systemImage: "hand.thumbsup.fill")
                            .font(.system(size: 12))
                            .lineLimit(1)
                            .foregroundColor(.gray)
                    }
                }
                WebImage(url: URL(string: article["Pic"]! + "@100w"), options: [.progressiveLoad])
                    .cornerRadius(4)
            }
        }
    })
}
#else
@ViewBuilder
func VideoCard(_ videoDetails: [String: String]) -> some View {
    NavigationLink(destination: { VideoDetailView(videoDetails: videoDetails) }, label: {
        VStack {
            HStack {
                WebImage(url: URL(string: videoDetails["Pic"]! + "@100w")!, options: [.progressiveLoad, .scaleDownLargeImages])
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
                Text(videoDetails["Title"]!)
                    .font(.system(size: 14, weight: .bold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer()
            }
            HStack {
                Image(systemName: "play.circle")
                Text(videoDetails["View"]!.shorter())
                    .offset(x: -3)
                Image(systemName: "person")
                Text(videoDetails["UP"]!)
                    .offset(x: -3)
                Spacer()
            }
            .lineLimit(1)
            .font(.system(size: 11))
            .opacity(0.6)
        }
    })
    .wrapIf({ if #available(watchOS 26.0, *) { true } else { false } }()) { content in
        if #available(watchOS 26.0, *) {
            content
                .buttonStyle(.glass)
        }
    }
    .buttonBorderShape(.roundedRectangle(radius: 14))
}

#if os(watchOS)
/// largeModeLagFree：屏宽只在启动时取一次。
/// WKInterfaceDevice 每次访问都是跨进程调用，写在 body 里会随滚动每帧重算；
/// 大图模式一屏两行卡片，等于每帧两次 IPC，这正是「切大图就卡」的头号开销。
private let watchScreenSize = WKInterfaceDevice.current().screenBounds.size

/// 手表端推荐页用：Button + 程序化导航，避免 NavigationLink 按压被列表手势吃掉
@ViewBuilder
func VideoCardButton(_ videoDetails: [String: String], large: Bool = false, onTap: @escaping () -> Void) -> some View {
    // 大图卡片尺寸先算死：封面 16:10，图片解码完不再重排版（重排正是滚动卡顿的来源之一）
    let largeCoverHeight = ((watchScreenSize.width - 20) * 10 / 16).rounded()
    Button(action: onTap, label: {
        VStack {
            if large {
                // 封面用「透明占位定尺寸 + overlay 画图」：图片比例再怪也不会撑大/撑偏卡片，
                // 卡片左右一定等宽对齐（.fill 撑满后由 clipped 裁掉多余部分）
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: largeCoverHeight)
                    .overlay {
                        // largeModeLagFree：400w 比卡片实际像素还大，收到 360×225 就够，
                        // 少解码约三成像素；fill 之后的裁剪交给下面的 clipShape
                        WebImage(url: URL(string: videoDetails["Pic"]! + "@360w_225h")!, options: [.scaleDownLargeImages])
                            .placeholder {
                                Rectangle()
                                    .foregroundColor(Color(hex: 0x3D3D3D))
                            }
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    }
                    // largeModeLagFree：这里原来还挂了一层 .clipped()，
                    // clipShape 已经裁过，两层离屏 mask 纯粹白烧 GPU
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                HStack {
                    Text(videoDetails["Title"]!)
                        .font(.system(size: 14, weight: .bold))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer()
                }
                .padding(.horizontal, 5)
                .padding(.top, 6)
            } else {
                HStack {
                    WebImage(url: URL(string: videoDetails["Pic"]! + "@100w")!, options: [.progressiveLoad, .scaleDownLargeImages])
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
                    Text(videoDetails["Title"]!)
                        .font(.system(size: 14, weight: .bold))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer()
                }
            }
            HStack {
                Image(systemName: "play.circle")
                Text(videoDetails["View"]!.shorter())
                    .offset(x: -3)
                Image(systemName: "person")
                Text(videoDetails["UP"]!)
                    .offset(x: -3)
                Spacer()
            }
            .lineLimit(1)
            .font(.system(size: 11))
            .opacity(0.6)
            .padding(.horizontal, large ? 5 : 0)
            .padding(.top, large ? 4 : 0)
            .padding(.bottom, large ? 4 : 0)
        }
        .padding(large ? 3 : 0)
        // 大图：一张实体浅灰圆角卡把封面 + 标题 + 播放量/UP 整块包住（封面四周留 3pt 当边框）
        .background {
            if large {
                // 实体色，不用毛玻璃：材质每帧都要实时模糊，大图行面积又是小图两倍多，正是整页卡顿主因
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(hex: 0x3A3A3C))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    })
    // VideoCardButtonPlain：不再自带 .glass —— List 行本身就是玻璃卡片，
    // 再套一层会变成「卡里套卡」，缝隙显成黑边、整体也小一圈
    .buttonBorderShape(.roundedRectangle(radius: 14))
}
#endif

@ViewBuilder
func BangumiCard(_ bangumiData: BangumiData) -> some View {
    NavigationLink(destination: { BangumiDetailView(bangumiData: bangumiData) }, label: {
        VStack {
            HStack {
                WebImage(url: URL(string: bangumiData.cover + "@100w")!, options: [.progressiveLoad, .scaleDownLargeImages])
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
                Text(bangumiData.title)
                    .font(.system(size: 14, weight: .bold))
                    .lineLimit(2)
                Spacer()
            }
            HStack {
                if let score = bangumiData.score {
                    Image(systemName: "star.fill")
                    Text(score.score ~ 1)
                        .offset(x: -3)
                }
                if let style = bangumiData.style {
                    Image(systemName: "sparkles")
                    Text(style)
                        .lineLimit(1)
                        .offset(x: -3)
                }
                Spacer()
            }
            .lineLimit(1)
            .font(.system(size: 11))
            .foregroundColor(.gray)
        }
    })
    .buttonBorderShape(.roundedRectangle(radius: 14))
}

@ViewBuilder
func LiveCard(_ liveDetails: [String: String]) -> some View {
    NavigationLink(destination: { LiveDetailView(liveDetails: liveDetails) }, label: {
        VStack {
            HStack {
                WebImage(url: URL(string: liveDetails["Cover"]! + "@100w")!, options: [.progressiveLoad, .scaleDownLargeImages])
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
                Text(liveDetails["Title"]!)
                    .font(.system(size: 14, weight: .bold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer()
            }
            HStack {
                Image(systemName: "tag")
                Text(liveDetails["Type"]!)
                    .offset(x: -3)
                Spacer()
            }
            .lineLimit(1)
            .font(.system(size: 11))
            .foregroundColor(.gray)
        }
    })
    .buttonBorderShape(.roundedRectangle(radius: 14))
}

struct SegmentedPicker: View {
    @Binding var selection: Int
    private var leftText: (any StringProtocol)?
    private var rightText: (any StringProtocol)?
    private var localizedLeftText: LocalizedStringKey?
    private var localizedRightText: LocalizedStringKey?
    @State private var selectionOffset: CGFloat = 0
    
    init(selection: Binding<Int>, leftText: LocalizedStringKey, rightText: LocalizedStringKey) {
        self._selection = selection
        self.localizedLeftText = leftText
        self.localizedRightText = rightText
    }
    init(selection: Binding<Bool>, leftText: LocalizedStringKey, rightText: LocalizedStringKey) {
        self._selection = Binding(get: { Int(selection.wrappedValue) }, set: { newValue in selection.wrappedValue = Bool(newValue) })
        self.localizedLeftText = leftText
        self.localizedRightText = rightText
    }
    @_disfavoredOverload
    init<S>(selection: Binding<Int>, leftText: S, rightText: S) where S: StringProtocol {
        self._selection = selection
        self.leftText = leftText
        self.rightText = rightText
    }
    @_disfavoredOverload
    init<S>(selection: Binding<Bool>, leftText: S, rightText: S) where S: StringProtocol {
        self._selection = Binding(get: { Int(selection.wrappedValue) }, set: { newValue in selection.wrappedValue = Bool(newValue) })
        self.leftText = leftText
        self.rightText = rightText
    }
    
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9.8)
                .fill(Color(hex: 0x5d5251))
                .frame(height: 36)
            HStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(hex: 0x7d7877))
                    .frame(width: 75, height: 32)
                    .offset(x: selectionOffset)
                Spacer()
            }
            .padding(.horizontal, 3)
            HStack {
                Group {
                    if let lt = leftText, let rt = rightText {
                        Text(lt)
                            .onTapGesture {
                                selection = 0
                                withAnimation(.easeOut(duration: 0.2)) {
                                    selectionOffset = 0
                                }
                            }
                        Text(rt)
                            .onTapGesture {
                                selection = 1
                                withAnimation(.easeOut(duration: 0.2)) {
                                    selectionOffset = 72
                                }
                            }
                    } else if let ldlt = localizedLeftText, let ldrt = localizedRightText {
                        Text(ldlt)
                            .onTapGesture {
                                selection = 0
                                withAnimation(.easeOut(duration: 0.2)) {
                                    selectionOffset = 0
                                }
                            }
                        Text(ldrt)
                            .onTapGesture {
                                selection = 1
                                withAnimation(.easeOut(duration: 0.2)) {
                                    selectionOffset = 72
                                }
                            }
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.1)
                .fontWeight(.semibold)
                .frame(width: 75, height: 32)
            }
        }
        .onAppear {
            selectionOffset = selection == 0 ? 0 : 72
        }
    }
}
#endif

@ViewBuilder
func LargeVideoCard(_ videoDetails: [String: String]) -> some View {
    #if os(watchOS)
    NavigationLink(destination: { VideoDetailView(videoDetails: videoDetails) }, label: {
        VStack {
            WebImage(url: URL(string: videoDetails["Pic"]! + "@400w")!, options: [.progressiveLoad, .scaleDownLargeImages])
                .placeholder {
                    RoundedRectangle(cornerRadius: 7)
                        .frame(width: watchScreenSize.width - 20, height: 80)
                        .foregroundColor(Color(hex: 0x3D3D3D))
                        .redacted(reason: .placeholder)
                }
                .resizable()
                .cornerRadius(7)
                .scaledToFit()
                .frame(width: watchScreenSize.width - 20)
            HStack {
                Text(videoDetails["Title"]!)
                    .font(.system(size: 14, weight: .bold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer()
            }
            HStack {
                Image(systemName: "play.circle")
                Text(videoDetails["View"]!.shorter())
                    .offset(x: -3)
                Image(systemName: "person")
                Text(videoDetails["UP"]!)
                    .offset(x: -3)
                Spacer()
            }
            .lineLimit(1)
            .font(.system(size: 11))
            .foregroundColor(.gray)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    })
    .buttonBorderShape(.roundedRectangle(radius: 14))
    #else
    VideoCard(videoDetails)
    #endif
}

private struct TipPayload: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let symbol: String
}

private final class TipCenter: ObservableObject {
    static let shared = TipCenter()
    @Published var current: TipPayload?
    private var dismissWorkItem: DispatchWorkItem?

    func show(text: String, symbol: String, duration: Double) {
        if Thread.isMainThread {
            present(text: text, symbol: symbol, duration: duration)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.present(text: text, symbol: symbol, duration: duration)
            }
        }
    }

    private func present(text: String, symbol: String, duration: Double) {
        dismissWorkItem?.cancel()
        withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
            current = TipPayload(text: text, symbol: symbol)
        }
        let workItem = DispatchWorkItem { [weak self] in
            withAnimation(.easeOut(duration: 0.2)) {
                self?.current = nil
            }
        }
        dismissWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + max(duration, 0.5), execute: workItem)
    }
}

struct TipOverlayView: View {
    @ObservedObject private var center = TipCenter.shared

    var body: some View {
        Group {
            if let tip = center.current {
                HStack(spacing: 5) {
                    if !tip.symbol.isEmpty {
                        Image(systemName: tip.symbol)
                    }
                    Text(tip.text)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.black.opacity(0.78), in: Capsule())
                .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                .padding(.horizontal, 10)
                .transition(.scale(scale: 0.85).combined(with: .opacity))
                .id(tip.id)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        #if os(watchOS)
        .padding(.bottom, 14)
        #else
        .padding(.bottom, 30)
        #endif
        .allowsHitTesting(false)
    }
}

func tipWithText(_ text: String, symbol: String = "", time: Double = 3.0) {
    TipCenter.shared.show(text: text, symbol: symbol, duration: time)
}

// swiftlint:disable unused_closure_parameter
extension Indicator where T == ProgressView<EmptyView, EmptyView> {
    static var activity: Indicator {
        Indicator { isAnimating, progress in
            ProgressView()
        }
    }
    
    static var progress: Indicator {
        Indicator { isAnimating, progress in
            ProgressView(value: progress.wrappedValue)
        }
    }
}
// swiftlint:enable unused_closure_parameter

struct UIImageTransfer: Transferable {
  let image: UIImage
  enum TransferError: Error {
    case importFailed
  }
  
  static var transferRepresentation: some TransferRepresentation {
    DataRepresentation(importedContentType: .image) { data in
        guard let uiImage = UIImage(data: data) else {
          throw TransferError.importFailed
        }
        return UIImageTransfer(image: uiImage)
    }
  }
}

@ViewBuilder
func Label(_ titleKey: LocalizedStringKey, privateSystemImage systemName: String) -> some View {
    Label(title: {
        Text(titleKey)
    }, icon: {
        Image(_internalSystemName: systemName)
    })
}

#if os(watchOS)
struct BlurBackground: ViewModifier {
    var imageUrl: URL?
    @State private var backgroundPicOpacity: CGFloat = 0.0
    func body(content: Content) -> some View {
        if #available(watchOS 10, *) {
            content
                .containerBackground(for: .navigation) {
                    if let imageUrl {
                        ZStack {
                            WebImage(url: imageUrl)
                                .onSuccess { _, _, _ in
                                    backgroundPicOpacity = 1.0
                                }
                                .resizable()
                                .scaledToFill()
                                .frame(width: watchScreenSize.width, height: watchScreenSize.height)
                                .blur(radius: 20)
                                .opacity(backgroundPicOpacity)
                                .animation(.easeOut(duration: 1.2), value: backgroundPicOpacity)
                            Color.black
                                .opacity(0.4)
                        }
                    }
                }
        } else {
            content
        }
    }
}

// Ext Keyboard
struct TextField: View {
    var titleKey: LocalizedStringResource?
    var titleKeyString: String?
    var text: Binding<String>
    var _onSubmit: () -> Void
    @AppStorage("IsUseExtKeyboard") private var _isUseExtKeyboard = false
    
    init(_ titleKey: LocalizedStringResource, text: Binding<String>, onSubmit: @escaping () -> Void = {}) {
        self.titleKey = titleKey
        self.text = text
        self._onSubmit = onSubmit
    }
    @_disfavoredOverload
    init(_ titleKey: String, text: Binding<String>, onSubmit: @escaping () -> Void = {}) {
        self.titleKeyString = titleKey
        self.text = text
        self._onSubmit = onSubmit
    }
    
    var body: some View {
        if _isUseExtKeyboard {
            if let titleKey {
                CepheusKeyboard(input: text, prompt: titleKey, defaultLanguage: "zh-hans-pinyin", onSubmit: { _onSubmit() })
            } else if let titleKeyString {
                CepheusKeyboard(input: text, prompt: LocalizedStringResource(stringLiteral: titleKeyString), defaultLanguage: "zh-hans-pinyin", onSubmit: { _onSubmit() })
            }
        } else {
            if let titleKey {
                SwiftUI.TextField(String(localized: titleKey), text: text)
                    .onSubmit(_onSubmit)
            } else if let titleKeyString {
                SwiftUI.TextField(titleKeyString, text: text)
                    .onSubmit(_onSubmit)
            }
        }
    }
}

#endif

#if os(watchOS)
// MARK: - 等级徽章
#if os(watchOS)
/// 等级徽章：直接画 B 站官方等级图标（LvBadge0~6 / 硬核 LvBadgeSenior，都是透明底矢量渲染），
/// 宽度随高度等比缩放；Lv6 且硬核会员时用官方「LV6+⚡」那张牌
struct WatchLevelBadge: View {
    var level: Int
    var tint: Color
    var height: CGFloat = 11
    /// 硬核会员：Lv6 时显示官方 LV6⚡ 图标
    var isSeniorMember: Bool = false

    private var badgeName: String {
        if level >= 6 && isSeniorMember { return "LvBadgeSenior" }
        return "LvBadge\(Swift.min(Swift.max(level, 0), 9))"
    }

    var body: some View {
        Image(badgeName)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(height: height)
    }
}
#endif

// MARK: - 视频亮度圆环
/// 视频亮度调节：外圈进度环 + 中间白色太阳，尺寸与「声音」行的音量控件对齐（72pt）
struct VideoBrightnessRingView: View {
    @Binding var dim: Double
    /// 视觉直径：按设计稿 72pt 等比缩放，用来和系统音量控件（截图实测约 43pt）对齐
    var diameter: CGFloat = 72
    @State private var level = 1.0
    /// 正在调节（表冠在动）时高亮放大，停手一会儿自动复位
    @State private var isAdjusting = false
    /// brightnessRingTapToggle：表冠焦点自己管 —— 点一下接管、再点一下脱离，
    /// 不再靠计时自动收起（那样焦点还在，用户会觉得「点了收不回来」）
    @FocusState private var crownFocused: Bool
    
    private var ringScale: CGFloat {
        diameter / 72
    }
    
    /// 高亮色：正常是白色；调节中用参考图里太阳的光束/核心黄
    private var sunAccent: Color {
        isAdjusting ? Color(red: 1.0, green: 0.80, blue: 0.16) : Color.white
    }
    
    private var ringTrackOpacity: Double {
        isAdjusting ? 0.34 : 0.22
    }
    
    /// 太阳光束透明度：参考图反解约 0.30（光束比中心圆淡），空闲时保持原观感
    private var raysOpacity: Double {
        isAdjusting ? 0.32 : (0.46 + 0.18 * level)
    }
    
    /// 外圈亮弧的进度：从表冠下限 0.2 起算，调到底时长度为 0，整圈只剩灰色轨道
    private var arcProgress: Double {
        Swift.max((level - 0.2) / 0.8, 0)
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(ringTrackOpacity), lineWidth: Swift.max(4 * ringScale, 2.2))
            Circle()
                .trim(from: 0, to: arcProgress)
                .stroke(sunAccent, style: StrokeStyle(lineWidth: Swift.max(4 * ringScale, 2.2), lineCap: .round))
                .rotationEffect(.degrees(-90))
                // 长度为 0 时把整条亮弧淡掉，避免圆头端点还留一个白点
                .opacity(arcProgress > 0.001 ? 1 : 0)
            ZStack {
                SunRaysShape(level: level)
                    .stroke(sunAccent, style: StrokeStyle(lineWidth: Swift.max(4 * ringScale, 2.2), lineCap: .round))
                    .opacity(raysOpacity)
                SunCoreShape(level: level)
                    .fill(sunAccent)
            }
            .frame(width: diameter * 0.46, height: diameter * 0.46)
        }
        .frame(width: diameter, height: diameter)
        .fixedSize()
        // 仿系统音量环：调节时整组放大，停手后缩回
        .scaleEffect(isAdjusting ? 1.08 : 1.0)
        .animation(.spring(response: 0.28, dampingFraction: 0.72), value: isAdjusting)
        .animation(.easeInOut(duration: 0.2), value: level)
        // brightnessRingDetachV2：脱离时彻底不可聚焦，焦点交还给列表，表冠回去滚列表
        .focusable(isAdjusting)
        .focused($crownFocused)
        // 表冠修饰符只在「正在调节」时存在：它一存在就会自己抢焦点，
        // 所以不能让它在脱离状态继续挂着，否则点第二次永远点不掉
        .modifier(CrownBrightnessWhenActive(active: isAdjusting, level: $level))
        .onChange(of: level) {
            dim = Swift.min(Swift.max(1.0 - level, 0), 0.8)
        }
        // brightnessRingTapToggle：焦点跟着点击走，高亮就跟系统音量环一样「点开亮、点掉灭」
        .onChange(of: crownFocused) {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) {
                isAdjusting = crownFocused
            }
        }
        .onTapGesture {
            // brightnessRingDetachV2：不再用时间去猜「这一下是接管还是脱离」，
            // 看当前是不是在调节就够 —— 没在调 = 接管，正在调 = 脱离
            if isAdjusting {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) {
                    isAdjusting = false
                }
                crownFocused = false
            } else {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) {
                    isAdjusting = true
                }
                // focusable 这一拍才刚变成 true，下一拍再把焦点交给它
                DispatchQueue.main.async {
                    crownFocused = true
                }
            }
        }
        .onAppear {
            level = Swift.min(Swift.max(1.0 - dim, 0.2), 1.0)
        }
    }
}


/// brightnessRingDetachV2：只有 active 时才把表冠接到这个视图上。
/// 表冠修饰符存在即会自己抢焦点，脱离状态下必须整条不存在，焦点才真的能放开。
private struct CrownBrightnessWhenActive: ViewModifier {
    var active: Bool
    @Binding var level: Double

    func body(content: Content) -> some View {
        if active {
            content.digitalCrownRotation($level, from: 0.2, through: 1.0, by: 0.02, sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: true)
        } else {
            content
        }
    }
}

/// 太阳中间的核心圆：亮度越高慢慢变大
struct SunCoreShape: Shape {
    var level: Double
    var animatableData: Double {
        get { level }
        set { level = newValue }
    }
    func path(in rect: CGRect) -> Path {
        let l = Swift.min(Swift.max(level, 0), 1)
        let radius = rect.width * (0.20 + 0.05 * l)
        return Path(ellipseIn: CGRect(x: rect.midX - radius, y: rect.midY - radius,
                                      width: radius * 2, height: radius * 2))
    }
}

/// 太阳的 8 条光束：低亮度聚成半透明圆点且离核心远，高亮度拉成短棒且贴近核心
struct SunRaysShape: Shape {
    var level: Double
    var animatableData: Double {
        get { level }
        set { level = newValue }
    }
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let l = Swift.min(Swift.max(level, 0), 1)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let inner = rect.width * (0.38 - 0.04 * l)
        let outer = inner + rect.width * (0.02 + 0.11 * l)
        for i in 0..<8 {
            let angle = Double(i) * .pi / 4
            path.move(to: CGPoint(x: center.x + CGFloat(cos(angle)) * inner,
                                  y: center.y + CGFloat(sin(angle)) * inner))
            path.addLine(to: CGPoint(x: center.x + CGFloat(cos(angle)) * outer,
                                     y: center.y + CGFloat(sin(angle)) * outer))
        }
        return path
    }
}
#endif
