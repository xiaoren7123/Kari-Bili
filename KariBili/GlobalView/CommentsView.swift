//
//
//  CommentsView.swift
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

import OSLog
import SwiftUI
#if os(watchOS)
import WatchKit
#endif
import UIKit
import DarockUI
import Alamofire
import SwiftyJSON
import DarockFoundation
import SDWebImageSwiftUI

/// B 站 rpid 统一走 `rpid_str`：数字字段解析大数会丢精度，拿去做 root/parent 会被当成无效值
func biliRpidString(_ json: JSON) -> String {
    if let value = json["rpid_str"].string, value != "" { return value }
    if let value = json["rpid"].string, value != "" { return value }
    if let value = json["rpid"].int { return String(value) }
    return "-1"
}

/// 发评论 / 回复的目标。用 item 驱动的 sheet：watchOS 上「先改 @State 再置 isPresented=true」
/// 时，sheet 内容会被复用成上一次（第一次甚至全空）的值，表现为长按一级评论却弹出
/// 「发送评论」、发出去成了新的一级评论。把目标打包成 item 就彻底避开这个陈旧值问题。
/// 登录态下判断某条评论能不能删：自己发的；或者自己是这条视频的 UP 主
func canDeleteBiliComment(_ row: [String: String], myUID: String, upperUID: String) -> Bool {
    guard !myUID.isEmpty else { return false }
    let senderID = row["SenderID"] ?? ""
    if !senderID.isEmpty && senderID != "E" && senderID == myUID {
        return true
    }
    return !upperUID.isEmpty && upperUID == myUID
}

/// 真实删除一条评论/回复（/x/v2/reply/del，需要 csrf）
/// deleteVariant：官方接口只要 oid / type / rpid / csrf，root 是楼中楼用的（楼根 rpid）。
/// 以前一级评论也把 rpid 自己当 root 发过去，服务端直接 -400 —— 表现就是
/// 「楼中楼能删、一级评论怎么点都删不掉」。这里按类型分开，失败再换写法重试。
func deleteBiliComment(oid: String, type: Int, rpid: String, root: String, sessdata: String, csrf: String, completion: @escaping (Bool, String) -> Void) {
    guard !oid.isEmpty, !rpid.isEmpty, rpid != "-1" else {
        completion(false, "评论不存在")
        return
    }
    guard !csrf.isEmpty, !sessdata.isEmpty else {
        completion(false, "请先登录")
        return
    }
    // deleteV2：del 比 add 更认账号，把 DedeUserID 也带上，否则容易被当成未登录（-101）
    let dedeUID = UserDefaults.standard.string(forKey: "DedeUserID") ?? ""
    let dedeMd5 = UserDefaults.standard.string(forKey: "DedeUserID__ckMd5") ?? ""
    var cookie = "SESSDATA=\(sessdata); bili_jct=\(csrf); buvid3=\(globalBuvid3); buvid4=\(globalBuvid4)"
    if !dedeUID.isEmpty { cookie += "; DedeUserID=\(dedeUID)" }
    if !dedeMd5.isEmpty { cookie += "; DedeUserID__ckMd5=\(dedeMd5)" }
    let headers: HTTPHeaders = [
        "cookie": cookie,
        "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36",
        "referer": "https://www.bilibili.com/",
        // deleteV2：del 对来源校验比列表接口严，补一个 Origin
        "origin": "https://www.bilibili.com"
    ]
    // deleteV2：一级评论三种 root 写法依次试（楼中楼带 root 一直能删，说明这接口吃 root）；
    // 楼中楼仍是先带楼根、再退化成不带 root
    let isRootComment = root.isEmpty || root == rpid
    // 官方文档里 del 只认 type / oid / rpid / csrf，root 不在参数表内：
    // 一级评论先按文档写法发一次，再退回带 root 的两种写法兜底
    let variants: [[String: String]] = isRootComment
        ? [[:], ["root": rpid], ["root": "0"]]
        : [["root": root], [:]]
    var lastMessage = "删除失败"

    func attempt(_ index: Int) {
        guard index < variants.count else {
            DispatchQueue.main.async {
                completion(false, lastMessage)
            }
            return
        }
        // rpid 用字符串直接下发：rpid_str 才是完整数值，转 Int 会丢精度
        var params: [String: String] = ["oid": oid, "type": String(type), "rpid": rpid, "csrf": csrf]
        for (key, value) in variants[index] {
            params[key] = value
        }
        AF.request("https://api.bilibili.com/x/v2/reply/del", method: .post, parameters: params, encoding: URLEncoding.httpBody, headers: headers).response { response in
            var code = -1
            var message = "删除失败"
            if let data = response.data, let json = try? JSON(data: data) {
                code = json["code"].int ?? -1
                if let msg = json["message"].string, !msg.isEmpty {
                    message = msg
                }
            }
            // 12022 = 已经被删除了：本来就是要这个结果，按成功算
            if code == 0 || code == 12022 {
                DispatchQueue.main.async {
                    completion(true, "已删除")
                }
            } else {
                switch code {
                case -403, -404:
                    lastMessage = "没有删除权限或评论不存在"
                case -111:
                    lastMessage = "登录已过期，请重新登录"
                case -352, -412:
                    lastMessage = "被风控拦了，稍后再试"
                default:
                    // deleteV2：把服务端码带出来，方便直接定位（截图就能看）
                    lastMessage = "删除失败(\(code)) \(message)"
                }
                attempt(index + 1)
            }
        }
    }
    attempt(0)
}

struct CommentSendTarget: Identifiable {
    let id = UUID()
    var rootRpid: String = ""
    var parentRpid: String = ""
    var toName: String = ""
    var rootIndex: Int = -1
}

struct CommentsView: View {
    var oid: String
    var type: Int = 1
    /// 详情页三页并存时，右上角「写评论」要跟着当前页显示/隐藏，
    /// 否则停在视频页也会看到评论页的按钮；单独用这个页面时保持默认 true
    var showsComposeToolbar: Bool = true

    @Environment(\.kariSwipeGuard) private var swipeGuard
    @AppStorage("DedeUserID") private var dedeUserID = ""
    @AppStorage("DedeUserID__ckMd5") private var dedeUserID__ckMd5 = ""
    @AppStorage("SESSDATA") private var sessdata = ""
    @AppStorage("bili_jct") private var biliJct = ""
    @State private var id = ""
    @State private var comments = [[String: String]]()
    @State private var sepTexts = [[String]]()
    @State private var emojiUrls = [[String]]()
    @State private var isEmoted = [Bool]()
    @State private var commentReplies = [[[String: String]]]()
    @State private var nowPage = 1
    @State private var isSenderDetailsPresented = [Bool]()
    @State private var isLoaded = false
    @State private var sendTarget: CommentSendTarget? = nil
    @State private var isNoMore = false
    @State private var presentRepliesGoto = ""
    @State private var presentRepliesRootData = [String: String]()
    @State private var isCommentRepliesPresented = false
    /// 当前打开的楼中楼属于一级评论里的第几条：楼中楼里删掉回复后要回来改这一条的预览
    @State private var presentRepliesRootIndex = 0
    @State private var presentImageItem: String?
    /// 点了正文里的 @用户名：要跳的用户 mid
    @State private var mentionedUserUid: String?
    /// 当前稿件的 UP 主 mid：用来判断"这是自己发布的视频"
    @State private var upperMid = ""
    var body: some View {
        Group {
#if os(watchOS)
            // 不用 List：watchOS 的行卡片去不掉（会在卡片外多塞一圈内边距，评论左右空白很大），
            // 删除态本来就是自己实现的长按手势，所以这里换成 ScrollView + LazyVStack，卡片自己画
            ScrollView {
                // cardTighterGap：上下两条评论卡片之间的空隙再收窄（6 → 3），
                // 卡片内部留白和字号都不动
                LazyVStack(spacing: 3) {
                    commentListContent
                }
                // replyInlinePlain：卡片左右只留一条 3pt 细缝，不碰屏幕边框，
                // 删除键与原位阴影在同一层 ZStack 里，跟着卡片一起变宽；字号不动
                .padding(.horizontal, 3)
                .padding(.vertical, 4)
            }
            .scrollIndicators(.never)
            .modifier(CommentScrollZeroMargins())
#else
            ScrollView {
                VStack {
                    commentListContent
                }
                .padding(.horizontal)
            }
#endif
        }
        .sheet(isPresented: $isCommentRepliesPresented, content: { CommentRepliesView(avid: id, type: type, goto: $presentRepliesGoto, rootData: $presentRepliesRootData, upperUID: upperMid, onReplyDeleted: { rpid in
            removeReplyPreview(rootIndex: presentRepliesRootIndex, rpid: rpid)
        }) })
        .sheet(item: $presentImageItem) { url in
            ImageViewerView(url: url)
        }
        // 正文里点 @用户名：拦下自定义链接，跳那个人的主页（不交给系统去开浏览器）
        .environment(\.openURL, OpenURLAction { url in
            if swipeGuard.isSwiping {
                return .handled
            }
            if url.scheme == "karibili", url.host == "user" {
                let uid = url.lastPathComponent
                if !uid.isEmpty {
                    mentionedUserUid = uid
                    return .handled
                }
            }
            return .systemAction
        })
        .navigationDestination(isPresented: Binding(get: { mentionedUserUid != nil }, set: { newValue in
            if !newValue { mentionedUserUid = nil }
        }), destination: {
            UserDetailView(uid: mentionedUserUid ?? "")
        })
        .toolbar {
            if showsComposeToolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: {
                        guard !swipeGuard.isSwiping else { return }
                        sendTarget = CommentSendTarget()
                    }, label: {
                        Image(systemName: "square.and.pencil")
                    })
                }
            }
        }
        .sheet(item: $sendTarget, content: { target in CommentSendView(oid: oid, type: type, replyRootRpid: target.rootRpid, replyParentRpid: target.parentRpid, replyToName: target.toName) { _ in self.ReloadReplies(at: target.rootIndex) } })
        .onAppear {
            if !isLoaded {
                ContinueLoadComment()
                isLoaded = true
            }
        }
    }
    
    /// 评论区列表内容：watch 用 List 渲染（左划删除只在 List 行上生效），iOS 仍用 ScrollView
    @ViewBuilder
    private var commentListContent: some View {
                if comments.count != 0 {
                    ForEach(0...comments.count - 1, id: \.self) { i in
                        self.commentItem(i)
#if os(watchOS)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            // 长按才进入删除态：普通左右滑仍然翻页（视频 / 相关推荐），
                            // 长按期间外层分页不会被带着一起滑；按住更久则打开回复
                            .modifier(CommentSwipeDeleteModifier(canDelete: canDeleteComment(at: i), onDelete: {
                                self.deleteComment(at: i)
                            }, onReply: {
                                let rpid = comments[i]["Rpid"] ?? "-1"
                                if rpid != "-1" && rpid != "" {
                                    self.sendTarget = CommentSendTarget(rootRpid: rpid, parentRpid: rpid,
                                                                        toName: comments[i]["Sender"] ?? "", rootIndex: i)
                                }
                            }))
#endif
                    }
                    if !isNoMore {
                        Button(action: {
                            guard !swipeGuard.isSwiping else { return }
                            nowPage += 1
                            ContinueLoadComment()
                        }, label: {
                            Text("Home.more")
                                .bold()
                        })
#if !os(watchOS)
                        .buttonStyle(.borderedProminent)
#endif
                    }
                } else {
                    if isNoMore {
                        Text("什么都木有")
                    } else {
                        ProgressView()
                    }
                }
    }

    /// 楼中楼里删掉一条回复后，一级评论页只做局部更新：
    /// 把这条从那行的楼中楼预览里摘掉。不重载列表，所以退回来时还停在原来的位置
    func removeReplyPreview(rootIndex: Int, rpid: String) {
        guard rootIndex >= 0, rootIndex < commentReplies.count else { return }
        commentReplies[rootIndex].removeAll { $0["Rpid"] == rpid }
    }

    func canDeleteComment(at i: Int) -> Bool {
        guard i >= 0, i < comments.count else { return false }
        return canDeleteBiliComment(comments[i], myUID: dedeUserID, upperUID: upperMid)
    }

    func deleteComment(at i: Int) {
        guard i >= 0, i < comments.count else { return }
        let rpid = comments[i]["Rpid"] ?? ""
        let targetOID = id.isEmpty ? oid : id
        // 一级评论：服务端删根评论会把整条楼中楼一起删掉
        deleteBiliComment(oid: targetOID, type: type, rpid: rpid, root: rpid, sessdata: sessdata, csrf: biliJct) { isDeleted, message in
            if isDeleted {
                tipWithText("已删除", symbol: "checkmark.circle.fill")
                // deleteV2：先把这一行从本地列表摘掉再刷新，
                // 免得刷新还没回来时看着像「删了但评论还在」
                if i < comments.count {
                    comments.remove(at: i)
                }
                // 删完自动刷新一次评论区
                ReloadAllComments()
            } else {
                tipWithText(message, symbol: "xmark.circle.fill")
            }
        }
    }

    func ContinueLoadComment() {
        if Int(oid) == nil, type == 1 {
            id = String(bv2av(bvid: oid))
        } else {
            id = oid
        }
        let headers: HTTPHeaders = [
            "cookie": "SESSDATA=\(sessdata);",
            "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
        ]
        requestJSON("https://api.bilibili.com/x/v2/reply?type=\(type)&oid=\(id)&sort=1&ps=20&pn=\(nowPage)", headers: headers) { respJson, isSuccess in
            if isSuccess {
                DispatchQueue(label: "com.darock.DarockBili.Comment-Load", qos: .background).async {
                    if !CheckBApiError(from: respJson) { return }
                    if let upMid = respJson["data"]["upper"]["mid"].int, upMid != 0 {
                        DispatchQueue.main.async { upperMid = String(upMid) }
                    }
                    let replies = respJson["data"]["replies"]
                    if replies.count == 0 {
                        isNoMore = true
                        return
                    }
                    // 置顶评论有时也会出现在普通 replies 列表里：按 rpid 判重，避免出现两条一模一样的
                    let pinnedRpid: String? = {
                        guard nowPage == 1, respJson["data"]["upper"]["top"].null == nil else { return nil }
                        let rpid = biliRpidString(respJson["data"]["upper"]["top"])
                        return rpid == "-1" ? nil : rpid
                    }()
                    var loadedRpids = Set(comments.compactMap { comment -> String? in
                        let rpid = comment["Rpid"] ?? ""
                        return rpid.isEmpty || rpid == "-1" ? nil : rpid
                    })
                    var calNum = 0
                    for reply in replies {
                        let rpid = biliRpidString(reply.1)
                        if rpid != "-1" && (loadedRpids.contains(rpid) || rpid == pinnedRpid) {
                            continue
                        }
                        if rpid != "-1" {
                            loadedRpids.insert(rpid)
                        }
                        isSenderDetailsPresented.append(false)
                        let repliesInComment = reply.1["replies"]
                        commentReplies.append([])
                        for sigReply in repliesInComment {
                            let sigRow: [String: String] = ["Text": sigReply.1["content"]["message"].string ?? "[加载失败]", "Sender": sigReply.1["member"]["uname"].string ?? "[加载失败]", "SenderPic": sigReply.1["member"]["avatar"].string ?? "E", "SenderID": sigReply.1["member"]["mid"].string ?? "E", "IP": commentIPLocation(sigReply.1), "Ctime": String(sigReply.1["ctime"].int ?? 0), "UserAction": String(sigReply.1["action"].int ?? 0), "Rpid": biliRpidString(sigReply.1), "Like": String(sigReply.1["like"].int ?? -1)]
                            commentReplies[calNum].append(sigRow)
                        }
                        let text = reply.1["content"]["message"].string ?? "[加载失败]"
                        var pictures = [String]()
                        for pic in reply.1["content"]["pictures"].arrayValue {
                            pictures.append(pic["img_src"].string ?? "[加载失败]")
                        }
                        var emoteInfo = ""
                        for (emote, info) in reply.1["content"]["emote"].dictionaryValue {
                            emoteInfo += "|\(emote)::\(info["url"].stringValue)"
                        }
                        // 这条评论 @ 到的用户：名字 → mid，正文里要把它们做成可点的
                        var mentionInfo = ""
                        for member in reply.1["content"]["members"].arrayValue {
                            let uname = member["uname"].string ?? ""
                            let mid = member["mid"].int64 ?? 0
                            if !uname.isEmpty && mid > 0 {
                                mentionInfo += "|\(uname)::\(mid)"
                            }
                        }
                        comments.append(["Text": text, "Sender": reply.1["member"]["uname"].string ?? "[加载失败]", "SenderPic": reply.1["member"]["avatar"].string ?? "E", "SenderID": reply.1["member"]["mid"].string ?? "E", "IP": commentIPLocation(reply.1), "Ctime": String(reply.1["ctime"].int ?? 0), "UserAction": String(reply.1["action"].int ?? 0), "Rpid": rpid, "Like": String(reply.1["like"].int ?? -1), "Pictures": pictures.joined(separator: "|"), "EmoteInfo": emoteInfo, "MentionInfo": mentionInfo])
                        calNum += 1
                    }
                    // Pinned comment
                    if nowPage == 1 && respJson["data"]["upper"]["top"].null == nil {
                        let reply = respJson["data"]["upper"]["top"]
                        let topRpid = biliRpidString(reply)
                        if topRpid != "-1" && loadedRpids.contains(topRpid) {
                            // 防止同一页重复加载时把置顶评论又插一遍
                            return
                        }
                        isSenderDetailsPresented.insert(false, at: 0)
                        let repliesInComment = reply["replies"]
                        commentReplies.insert([], at: 0)
                        for sigReply in repliesInComment {
                            commentReplies[0].append(["Text": sigReply.1["content"]["message"].string ?? "[加载失败]", "Sender": sigReply.1["member"]["uname"].string ?? "[加载失败]", "SenderPic": sigReply.1["member"]["avatar"].string ?? "E", "SenderID": sigReply.1["member"]["mid"].string ?? "E", "IP": commentIPLocation(sigReply.1), "Ctime": String(sigReply.1["ctime"].int ?? 0), "UserAction": String(sigReply.1["action"].int ?? 0), "Rpid": biliRpidString(sigReply.1), "Like": String(sigReply.1["like"].int ?? -1)])
                        }
                        let text = reply["content"]["message"].string ?? "[加载失败]"
                        var pictures = [String]()
                        for pic in reply["content"]["pictures"].arrayValue {
                            pictures.append(pic["img_src"].string ?? "[加载失败]")
                        }
                        var emoteInfo = ""
                        for (emote, info) in reply["content"]["emote"].dictionaryValue {
                            emoteInfo += "|\(emote)::\(info["url"].stringValue)"
                        }
                        var mentionInfo = ""
                        for member in reply["content"]["members"].arrayValue {
                            let uname = member["uname"].string ?? ""
                            let mid = member["mid"].int64 ?? 0
                            if !uname.isEmpty && mid > 0 {
                                mentionInfo += "|\(uname)::\(mid)"
                            }
                        }
                        comments.insert(["Text": text, "Sender": reply["member"]["uname"].string ?? "[加载失败]", "SenderPic": reply["member"]["avatar"].string ?? "E", "SenderID": reply["member"]["mid"].string ?? "E", "IP": commentIPLocation(reply), "Ctime": String(reply["ctime"].int ?? 0), "UserAction": String(reply["action"].int ?? 0), "Rpid": topRpid, "Like": String(reply["like"].int ?? -1), "Pictures": pictures.joined(separator: "|"), "EmoteInfo": emoteInfo, "MentionInfo": mentionInfo, "IsPinned": "true"], at: 0)
                        if topRpid != "-1" {
                            loadedRpids.insert(topRpid)
                        }
                    }
                }
            } else {
                Logger().error("There is an error when request comments from Bilibili server")
            }
        }
    }

    @ViewBuilder func commentItem(_ i: Int) -> some View {

                        VStack {
                            HStack {
                                WebImage(url: URL(string: comments[i]["SenderPic"]!))
                                    .resizable()
                                    .frame(width: 35, height: 35)
                                    .clipShape(Circle())
                                    .contentShape(Circle())
                                    // 只有点到头像才进对方主页
                                    .onTapGesture {
                                        if !swipeGuard.isSwiping {
                                            isSenderDetailsPresented[i] = true
                                        }
                                    }
                                VStack(alignment: .leading) {
                                    HStack {
                                        Text(comments[i]["Sender"]!)
                                            .font(.system(size: 14, weight: .bold))
                                            .lineLimit(1)
                                            // 只有点到名字才进对方主页（点 IP / 时间不算）
                                            .contentShape(Rectangle())
                                            .onTapGesture {
                                                if !swipeGuard.isSwiping {
                                                    isSenderDetailsPresented[i] = true
                                                }
                                            }
                                    }
                                    HStack(spacing: 4) {
                                        Text(comments[i]["IP"]!)
                                            .font(.system(size: 10))
                                            .lineLimit(1)
                                            .opacity(0.6)
                                        Spacer(minLength: 4)
                                        Text(biliCommentTimeText(comments[i]["Ctime"] ?? "0"))
                                            .font(.system(size: 10))
                                            .lineLimit(1)
                                            .opacity(0.6)
                                            .layoutPriority(1)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .navigationDestination(isPresented: $isSenderDetailsPresented[i], destination: { UserDetailView(uid: comments[i]["SenderID"]!, ipLocationHint: comments[i]["IP"]!) })
                                Spacer()
                                if comments[i]["IsPinned"] == "true" {
                                    Image(systemName: "pin.fill")
                                        .foregroundStyle(.accent)
                                        .rotationEffect(.degrees(45))
                                }
                            }
                            HStack {
                                #if !os(watchOS)
                                CopyableView(comments[i]["Text"]!) {
                                    Text(comments[i]["Text"]!)
                                        .font(.system(size: 16, weight: .bold))
                                        .lineLimit((comments[i]["isFull"] ?? "false") == "true" ? 1000 : 8)
                                        .onTapGesture {
                                            comments[i].updateValue((comments[i]["isFull"] ?? "false") == "true" ? "false" : "true", forKey: "isFull")
                                        }
                                }
                                #else
                                BiliEmojiText(text: comments[i]["Text"]!, fontSize: 16, emoteInfo: comments[i]["EmoteInfo"] ?? "", mentionInfo: comments[i]["MentionInfo"] ?? "", lineLimit: (comments[i]["isFull"] ?? "false") == "true" ? 1000 : 8)
                                    .onTapGesture {
                                        if !swipeGuard.isSwiping {
                                            comments[i].updateValue((comments[i]["isFull"] ?? "false") == "true" ? "false" : "true", forKey: "isFull")
                                        }
                                    }
                                #endif
                                Spacer()
                            }
                            if !comments[i]["Pictures"]!.isEmpty {
                                let picUrls = comments[i]["Pictures"]!.components(separatedBy: "|")
                                ForEach(0..<picUrls.count, id: \.self) { i in
                                    WebImage(url: URL(string: picUrls[i] + "@200w_150h_0e"))
                                        .resizable()
                                        .scaledToFill()
                                        .frame(maxHeight: 100)
                                        .clipped()
                                        .cornerRadius(10)
                                        .contentShape(RoundedRectangle(cornerRadius: 10))
                                        .onTapGesture {
                                            if !swipeGuard.isSwiping {
                                                presentImageItem = picUrls[i]
                                            }
                                        }
                                }
                            }
                            if commentReplies[i].count != 0 {
                                self.replyPreviewBlock(i)
                            }
                            HStack(spacing: 14) {
                                #if os(watchOS)
                                // 官方评论卡的样式：细描边拇指 + 灰色数字，点亮变粉
                                Button(action: {
                                    self.sendCommentAction(at: i, isHate: false)
                                }, label: {
                                    HStack(spacing: 3) {
                                        Image(systemName: comments[i]["UserAction"]! == "1" ? "hand.thumbsup.fill" : "hand.thumbsup")
                                            .font(.system(size: 14))
                                        Text(comments[i]["Like"]! == "-1" ? "" : comments[i]["Like"]!)
                                            .font(.system(size: 12))
                                            .lineLimit(1)
                                    }
                                    .foregroundColor(comments[i]["UserAction"]! == "1" ? Color(hex: 0xF889BA) : Color.white.opacity(0.55))
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 4)
                                    .contentShape(Rectangle())
                                })
                                .buttonStyle(.plain)
                                Button(action: {
                                    self.sendCommentAction(at: i, isHate: true)
                                }, label: {
                                    Image(systemName: comments[i]["UserAction"]! == "2" ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                                        .font(.system(size: 12))
                                        .foregroundColor(comments[i]["UserAction"]! == "2" ? Color(hex: 0xF889BA) : Color.white.opacity(0.55))
                                })
                                .buttonStyle(.plain)
                                #else
                                Label(comments[i]["Like"]!, systemImage: comments[i]["UserAction"]! == "1" ? "hand.thumbsup.fill" : "hand.thumbsup")
                                    .font(.system(size: 14))
                                    .foregroundColor(comments[i]["UserAction"]! == "1" ? Color(hex: 0xF889BA) : .white)
                                    .lineLimit(1)
                                    .opacity(comments[i]["UserAction"]! == "1" ? 1 : 0.6)
                                    .onTapGesture { self.sendCommentAction(at: i, isHate: false) }
                                Label("", systemImage: comments[i]["UserAction"]! == "2" ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                                    .font(.system(size: 14))
                                    .foregroundColor(comments[i]["UserAction"]! == "2" ? Color(hex: 0xF889BA) : .white)
                                    .lineLimit(1)
                                    .opacity(comments[i]["UserAction"]! == "2" ? 1 : 0.6)
                                    .onTapGesture { self.sendCommentAction(at: i, isHate: true) }
                                #endif
                                Spacer()
                            }
                            Divider()
                                .opacity(0.28)
                        }
                        #if os(watchOS)
                        // cardFullBleedWider：左右只留 5pt，多出来的宽度全给正文/头像/点赞行
                        .padding(.horizontal, 5)
                        .padding(.top, 7)
                        .padding(.bottom, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        // cardFrostedGlass：一级评论卡片改成灰色毛玻璃 ——
                        // 毛玻璃打底 + 一层很淡的灰（0x3A3A3C 35%）压出「灰」的观感，
                        // 圆角 13、内边距、字号、删除态都不动
                        .background {
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(.ultraThinMaterial)
                        }
                        .background {
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(Color(hex: 0x3A3A3C).opacity(0.35))
                        }
                        #else
                        .padding(5)
                        #endif
                        .contentShape(Rectangle())
                        #if !os(watchOS)
                        .onLongPressGesture(minimumDuration: 0.45) {
                            let rpid = comments[i]["Rpid"] ?? "-1"
                            if rpid != "-1" && rpid != "" {
                                sendTarget = CommentSendTarget(rootRpid: rpid, parentRpid: rpid,
                                                               toName: comments[i]["Sender"] ?? "", rootIndex: i)
                            }
                        }
                        #endif
                    
    }

    @ViewBuilder func replyPreviewBlock(_ i: Int) -> some View {
        if i < commentReplies.count && commentReplies[i].count != 0 {
            let box = VStack {
                ForEach(0..<commentReplies[i].count, id: \.self) { j in
                    self.replyPreviewRow(i, j)
                }
            }
            .padding()
            if #available(iOS 26.0, watchOS 26.0, *) {
                box
                    .glassEffect(in: RoundedRectangle(cornerRadius: 7))
            } else {
                box
                    .background {
                        RoundedRectangle(cornerRadius: 7)
                            .foregroundColor(.white)
                            .opacity(0.5)
                    }
            }
        }
    }

    @ViewBuilder func replyPreviewRow(_ i: Int, _ j: Int) -> some View {
        HStack {
            self.replyPreviewText(i: i, j: j)
                .font(.system(size: 12))
                .lineLimit(1)
            Spacer()
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if !swipeGuard.isSwiping, i < commentReplies.count && j < commentReplies[i].count {
                presentRepliesGoto = commentReplies[i][j]["Rpid"] ?? "-1"
                presentRepliesRootData = comments[i]
                presentRepliesRootIndex = i
                isCommentRepliesPresented = true
            }
        }
        .onLongPressGesture(minimumDuration: 0.45) {
            if i < commentReplies.count && j < commentReplies[i].count {
                let parentRpid = commentReplies[i][j]["Rpid"] ?? "-1"
                if parentRpid != "-1" && parentRpid != "" {
                    sendTarget = CommentSendTarget(rootRpid: comments[i]["Rpid"] ?? "", parentRpid: parentRpid,
                                                   toName: commentReplies[i][j]["Sender"] ?? "", rootIndex: i)
                }
            }
        }
    }

    func replyPreviewText(i: Int, j: Int) -> Text {
        guard i < commentReplies.count, j < commentReplies[i].count else { return Text("") }
        let sender = commentReplies[i][j]["Sender"] ?? ""
        let text = commentReplies[i][j]["Text"] ?? ""
        return Text(sender + ":").foregroundColor(.blue) + Text(text)
    }
    func sendCommentAction(at i: Int, isHate: Bool) {
        guard !swipeGuard.isSwiping else { return }
        guard i >= 0, i < comments.count else { return }
        let original = comments[i]
        let current = original["UserAction"] ?? "0"
        let target = isHate ? (current == "2" ? 0 : 1) : (current == "1" ? 0 : 1)
        // 点下立刻生效：颜色和点赞数都先在本地改，不等接口回包（等回包就是「慢半拍」）
        let newAction = isHate ? (current == "2" ? "0" : "2") : (current == "1" ? "0" : "1")
        var optimistic = original
        optimistic["UserAction"] = newAction
        if !isHate {
            let oldLike = Int(original["Like"] ?? "") ?? -1
            if oldLike >= 0 {
                var newLike = oldLike
                if newAction == "1" { newLike += 1 }
                if current == "1" && newAction != "1" { newLike -= 1 }
                optimistic["Like"] = String(max(0, newLike))
            }
        }
        withAnimation(.easeOut(duration: 0.12)) { comments[i] = optimistic }
        let rpid = Int64(original["Rpid"] ?? "-1") ?? -1
        let headers: HTTPHeaders = [
            "cookie": "SESSDATA=\(sessdata); buvid3=\(globalBuvid3); buvid4=\(globalBuvid4)",
            "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
        ]
        let params = BiliCommentLike(type: type, oid: id, rpid: rpid, action: target, csrf: biliJct)
        let url = isHate ? "https://api.bilibili.com/x/v2/reply/hate" : "https://api.bilibili.com/x/v2/reply/action"
        AF.request(url, method: .post, parameters: params, headers: headers).response { response in
            // 只认「服务端明确成功」，其余（网络错、风控、code != 0）一律回滚刚才的乐观更新
            var isOK = (200...299).contains(response.response?.statusCode ?? 0)
            if let data = response.data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let code = json["code"] as? Int {
                isOK = (code == 0)
            }
            DispatchQueue.main.async {
                guard i < comments.count else { return }
                if !isOK {
                    withAnimation(.easeOut(duration: 0.12)) { comments[i] = original }
                }
            }
        }
    }
    func ReloadAllComments() {
        nowPage = 1
        isNoMore = false
        comments.removeAll()
        commentReplies.removeAll()
        sepTexts.removeAll()
        emojiUrls.removeAll()
        isEmoted.removeAll()
        isSenderDetailsPresented.removeAll()
        ContinueLoadComment()
    }
    func ReloadReplies(at index: Int) {
        guard index >= 0, index < comments.count else {
            // 新发表的顶层评论：整页重新拉一次，保证自己刚发的评论立刻出现在列表里
            ReloadAllComments()
            return
        }
        guard let rootRpid = comments[index]["Rpid"], rootRpid != "-1", rootRpid != "" else { return }
        let headers: HTTPHeaders = [
            "cookie": "SESSDATA=\(sessdata);",
            "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
        ]
        requestJSON("https://api.bilibili.com/x/v2/reply/reply?type=\(type)&oid=\(id)&root=\(rootRpid)", headers: headers) { respJson, isSuccess in
            guard isSuccess, CheckBApiError(from: respJson, noTip: true) else { return }
            var newReplies = [[String: String]]()
            for reply in respJson["data"]["replies"] {
                newReplies.append(["Text": reply.1["content"]["message"].string ?? "[加载失败]", "Sender": reply.1["member"]["uname"].string ?? "[加载失败]", "SenderPic": reply.1["member"]["avatar"].string ?? "E", "SenderID": reply.1["member"]["mid"].string ?? "E", "IP": commentIPLocation(reply.1), "Ctime": String(reply.1["ctime"].int ?? 0), "UserAction": String(reply.1["action"].int ?? 0), "Rpid": biliRpidString(reply.1), "Like": String(reply.1["like"].int ?? -1)])
            }
            DispatchQueue.main.async {
                if index < commentReplies.count {
                    commentReplies[index] = newReplies
                }
            }
        }
    }
    
    struct CommentRepliesView: View {
        var avid: String
        var type: Int
        @Binding var goto: String
        @Binding var rootData: [String: String]
        /// 外层评论区拿到的 UP 主 mid：自己投稿的稿件里可以删任何人的回复
        var upperUID: String = ""
        /// 楼中楼里删掉一条回复后回调（传被删的 rpid）：
        /// 外层一级评论页只做局部更新（预览里摘掉那一条），绝不整表重载 ——
        /// 整表重载会把外层滚动位置顶回最上面
        var onReplyDeleted: ((String) -> Void)? = nil
        @AppStorage("DedeUserID") private var dedeUserID = ""
        @AppStorage("DedeUserID__ckMd5") private var dedeUserID__ckMd5 = ""
        @AppStorage("SESSDATA") private var sessdata = ""
        @AppStorage("bili_jct") private var biliJct = ""
        @State private var replies = [[String: String]]()
        @State private var isSenderDetailsPresented = [Bool]()
        @State private var currentPresentationDetent = PresentationDetent.medium
        @State private var sendTarget: CommentSendTarget? = nil
        /// 楼中楼里点了 @用户名：要跳的用户 mid
        @State private var mentionedReplyUserUid: String?
        /// 刚发出去、服务端还没回落的那几条回复（本地先插到列表末尾立刻可见）
        @State private var pendingReplies = [[String: String]]()
        /// 自己的昵称和头像（给本地待定条目用，进页面时取一次）
        @State private var myReplyName = ""
        @State private var myReplyAvatar = ""
        /// 发完回复后的补拉任务：B 站回复列表有缓存，过一两秒再拉几轮确认，成功后把待定条目换掉
        @State private var replySyncTask: Task<Void, Never>? = nil
        /// 发完回复后滚到刚插进去的那一条
        @State private var scrollToReplyId: String? = nil
        var body: some View {
            NavigationStack {
                ScrollViewReader { proxy in
                Group {
#if os(watchOS)
                    // 楼中楼同样换 List，自己发的回复才能左划删除
                    List {
                        replyListContent
                    }
                    .listStyle(.plain)
#else
                    ScrollView {
                        VStack {
                            replyListContent
                        }
                        .padding(.horizontal)
                    }
                    .listStyle(.plain)
#endif
                }
                    .onAppear {
                        // 点开回复、切换 detent、关闭发送面板都会再次触发 onAppear，
                        // 以前每次都 append 一遍，于是同一条回复出现两条。
                        if replies.isEmpty {
                            LoadReplies()
                        }
                        if !goto.isEmpty && goto != "-1" {
                            proxy.scrollTo(goto, anchor: .top)
                        }
                        if myReplyName.isEmpty {
                            Task {
                                if let info = await BiliAPI.shared.userInfo() {
                                    myReplyName = info.name
                                    myReplyAvatar = info.face
                                }
                            }
                        }
                    }
                    .onChange(of: scrollToReplyId) { _, newId in
                        guard let newId else { return }
                        scrollToReplyId = nil
                        // 等这一行真的插进列表后再滚过去
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                            withAnimation(.easeOut(duration: 0.2)) {
                                proxy.scrollTo(newId, anchor: .bottom)
                            }
                        }
                    }
                }
                .navigationTitle("评论回复")
                // 楼中楼正文里的 @用户名同样可点，跳那个人的主页
                .environment(\.openURL, OpenURLAction { url in
                    if url.scheme == "karibili", url.host == "user" {
                        let uid = url.lastPathComponent
                        if !uid.isEmpty {
                            mentionedReplyUserUid = uid
                            currentPresentationDetent = .large
                            return .handled
                        }
                    }
                    return .systemAction
                })
                .navigationDestination(isPresented: Binding(get: { mentionedReplyUserUid != nil }, set: { newValue in
                    if !newValue { mentionedReplyUserUid = nil }
                }), destination: {
                    UserDetailView(uid: mentionedReplyUserUid ?? "")
                })
            }
            .presentationDetents([.medium, .large], selection: $currentPresentationDetent)
            .sheet(item: $sendTarget, content: { target in
                CommentSendView(oid: avid, type: type, replyRootRpid: target.rootRpid, replyParentRpid: target.parentRpid, replyToName: target.toName) { text in
                    handleReplySent(text: text)
                }
            })
            .onDisappear {
                replySyncTask?.cancel()
                replySyncTask = nil
            }
        }

        /// 回复发送成功：先在本地立刻插一条显示出来（不等服务端列表刷新），
        /// 再隔一会儿补拉几轮，服务端返回这条后把本地那条换掉。
        func handleReplySent(text: String) {
            let now = Int(Date().timeIntervalSince1970)
            let pendingId = "pending-\(UUID().uuidString)"
            let row: [String: String] = [
                "Text": text,
                "Sender": myReplyName.isEmpty ? "我" : myReplyName,
                "SenderPic": myReplyAvatar.isEmpty ? "E" : myReplyAvatar,
                "SenderID": dedeUserID,
                "IP": "",
                "Ctime": String(now),
                "UserAction": "0",
                "Rpid": pendingId,
                "Like": "0",
                "EmoteInfo": "",
                "MentionInfo": ""
            ]
            withAnimation(.easeOut(duration: 0.15)) {
                pendingReplies.append(row)
                isSenderDetailsPresented.append(false)
            }
            scrollToReplyId = pendingId
            // B 站楼中楼接口有缓存，刚发完马上拉常常还没有这一条；隔几秒补拉，
            // 服务端出现后由 LoadReplies 的合并逻辑自动把本地的待定条目撤掉
            replySyncTask?.cancel()
            replySyncTask = Task { @MainActor in
                for delay in [1_200_000_000, 2_500_000_000, 5_000_000_000, 10_000_000_000] as [UInt64] {
                    try? await Task.sleep(nanoseconds: delay)
                    if Task.isCancelled { return }
                    if pendingReplies.isEmpty { return }
                    LoadReplies()
                }
            }
        }

        /// 楼中楼列表内容（watch 用 List 才能左划删除）
        @ViewBuilder
        private var replyListContent: some View {
            let shown = replies + pendingReplies
            if shown.count != 0 {
                ForEach(0...shown.count - 1, id: \.self) { i in
                    VStack {
                        HStack {
                            WebImage(url: URL(string: shown[i]["SenderPic"]!))
                                .resizable()
                                .frame(width: 35, height: 35)
                                .clipShape(Circle())
                            VStack(alignment: .leading) {
                                HStack {
                                    Text(shown[i]["Sender"]!)
                                        .font(.system(size: 14, weight: .bold))
                                        .lineLimit(1)
                                }
                                HStack(spacing: 6) {
                                    Text(shown[i]["IP"]!)
                                        .font(.system(size: 10))
                                        .lineLimit(1)
                                        .opacity(0.6)
                                    Spacer(minLength: 4)
                                    Text(biliCommentTimeText(shown[i]["Ctime"] ?? "0"))
                                        .font(.system(size: 11))
                                        .lineLimit(1)
                                        .opacity(0.85)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .navigationDestination(isPresented: Binding(get: { i < isSenderDetailsPresented.count ? isSenderDetailsPresented[i] : false }, set: { newValue in
                                if i < isSenderDetailsPresented.count { isSenderDetailsPresented[i] = newValue }
                            }), destination: { UserDetailView(uid: shown[i]["SenderID"]!, ipLocationHint: shown[i]["IP"]!) })
                            Spacer()
                        }
                        .onTapGesture {
                            if i < isSenderDetailsPresented.count {
                                isSenderDetailsPresented[i] = true
                                currentPresentationDetent = .large
                            }
                        }
                        HStack {
                            BiliEmojiText(text: shown[i]["Text"]!, fontSize: 16, emoteInfo: shown[i]["EmoteInfo"] ?? "", mentionInfo: shown[i]["MentionInfo"] ?? "", lineLimit: (shown[i]["isFull"] ?? "false") == "true" ? 1000 : 8)
                                .onTapGesture {
                                    // 待定条目不在 replies 里，展开状态只对服务端已确认的那几条改
                                    if i < replies.count {
                                        replies[i].updateValue((replies[i]["isFull"] ?? "false") == "true" ? "false" : "true", forKey: "isFull")
                                    }
                                }
                            Spacer()
                        }
                        HStack {
                            Label(shown[i]["Like"]!, systemImage: shown[i]["UserAction"]! == "1" ? "hand.thumbsup.fill" : "hand.thumbsup")
                                .font(.system(size: 14))
                                .foregroundColor(shown[i]["UserAction"]! == "1" ? Color(hex: 0xF889BA) : .white)
                                .lineLimit(1)
                                .opacity(shown[i]["UserAction"]! == "1" ? 1 : 0.6)
                                .onTapGesture { self.sendReplyAction(at: i, isHate: false) }
                            Label("", systemImage: shown[i]["UserAction"]! == "2" ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                                .font(.system(size: 14))
                                .foregroundColor(shown[i]["UserAction"]! == "2" ? Color(hex: 0xF889BA) : .white)
                                .lineLimit(1)
                                .opacity(shown[i]["UserAction"]! == "2" ? 1 : 0.6)
                                .onTapGesture { self.sendReplyAction(at: i, isHate: true) }
                            Spacer()
                        }
                        Divider()
                    }
                    .id(shown[i]["Rpid"]!)
                    .padding(5)
#if os(watchOS)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        if canDeleteReply(at: i) {
                            Button(role: .destructive, action: {
                                deleteReply(at: i)
                            }, label: {
                                Image(systemName: "xmark.bin.fill")
                            })
                        }
                    }
#endif
                    .contentShape(Rectangle())
                    .onLongPressGesture(minimumDuration: 0.45) {
                        let rpid = shown[i]["Rpid"] ?? "-1"
                        // 还没被服务端确认的待定条目没有真实 rpid，不能拿来回复/删除
                        if i < replies.count && rpid != "-1" && rpid != "" {
                            sendTarget = CommentSendTarget(rootRpid: rootData["Rpid"] ?? "", parentRpid: rpid,
                                                           toName: shown[i]["Sender"] ?? "")
                        }
                    }
                }
            } else {
                ProgressView()
            }
        }

        func sendReplyAction(at i: Int, isHate: Bool) {
            // 只是本地待定的条目还没有真实 rpid，点赞等数组查不到，直接忽略
            guard i >= 0, i < replies.count else { return }
            let original = replies[i]
            let current = original["UserAction"] ?? "0"
            let target = isHate ? (current == "2" ? 0 : 1) : (current == "1" ? 0 : 1)
            let newAction = isHate ? (current == "2" ? "0" : "2") : (current == "1" ? "0" : "1")
            // 和一级评论保持一致：先本地同步改颜色与点赞数，接口失败再回滚
            var optimistic = original
            optimistic["UserAction"] = newAction
            if !isHate {
                let oldLike = Int(original["Like"] ?? "") ?? -1
                if oldLike >= 0 {
                    var newLike = oldLike
                    if newAction == "1" { newLike += 1 }
                    if current == "1" && newAction != "1" { newLike -= 1 }
                    optimistic["Like"] = String(max(0, newLike))
                }
            }
            withAnimation(.easeOut(duration: 0.12)) { replies[i] = optimistic }
            let rpid = Int64(original["Rpid"] ?? "-1") ?? -1
            let headers: HTTPHeaders = [
                "cookie": "SESSDATA=\(sessdata); buvid3=\(globalBuvid3); buvid4=\(globalBuvid4)",
                "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
            ]
            let params = BiliCommentLike(type: type, oid: avid, rpid: rpid, action: target, csrf: biliJct)
            let url = isHate ? "https://api.bilibili.com/x/v2/reply/hate" : "https://api.bilibili.com/x/v2/reply/action"
            AF.request(url, method: .post, parameters: params, headers: headers).response { response in
                var isOK = (200...299).contains(response.response?.statusCode ?? 0)
                if let data = response.data,
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let code = json["code"] as? Int {
                    isOK = (code == 0)
                }
                DispatchQueue.main.async {
                    guard i < replies.count else { return }
                    if !isOK {
                        withAnimation(.easeOut(duration: 0.12)) { replies[i] = original }
                    }
                }
            }
        }
        func canDeleteReply(at i: Int) -> Bool {
            guard i >= 0, i < replies.count else { return false }
            return canDeleteBiliComment(replies[i], myUID: dedeUserID, upperUID: upperUID)
        }

        func deleteReply(at i: Int) {
            guard i >= 0, i < replies.count else { return }
            let rpid = replies[i]["Rpid"] ?? ""
            let root = rootData["Rpid"] ?? ""
            deleteBiliComment(oid: avid, type: type, rpid: rpid, root: root, sessdata: sessdata, csrf: biliJct) { isDeleted, message in
                if isDeleted {
                    tipWithText("已删除", symbol: "checkmark.circle.fill")
                    // 只把这一行从本地摘掉：不整表替换（LoadReplies 会让列表重建、跳回顶部），
                    // 删除后仍然停在楼中楼当前这一屏
                    if i < replies.count {
                        replies.remove(at: i)
                    }
                    if i < isSenderDetailsPresented.count {
                        isSenderDetailsPresented.remove(at: i)
                    }
                    // 外层一级评论页同步摘掉这条预览（局部更新，不动滚动位置）
                    onReplyDeleted?(rpid)
                } else {
                    tipWithText(message, symbol: "xmark.circle.fill")
                }
            }
        }

        func LoadReplies() {
            guard let rootRpid = rootData["Rpid"], rootRpid != "-1", rootRpid != "" else { return }
            let headers: HTTPHeaders = [
                "cookie": "SESSDATA=\(sessdata);",
                "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
            ]
            requestJSON("https://api.bilibili.com/x/v2/reply/reply?type=\(type)&oid=\(avid)&root=\(rootRpid)", headers: headers) { respJson, isSuccess in
                guard isSuccess, CheckBApiError(from: respJson, noTip: true) else { return }
                var newReplies = [[String: String]]()
                var seenRpids = Set<String>()
                for reply in respJson["data"]["replies"] {
                    let rpidKey = reply.1["rpid_str"].string ?? String(reply.1["rpid"].int ?? -1)
                    if rpidKey != "-1" {
                        if seenRpids.contains(rpidKey) { continue }
                        seenRpids.insert(rpidKey)
                    }
                    var emoteInfo = ""
                    for (emote, info) in reply.1["content"]["emote"].dictionaryValue {
                        emoteInfo += "|\(emote)::\(info["url"].stringValue)"
                    }
                    // 楼中楼里 @ 到的用户也做成可点的
                    var mentionInfo = ""
                    for member in reply.1["content"]["members"].arrayValue {
                        let uname = member["uname"].string ?? ""
                        let mid = member["mid"].int64 ?? 0
                        if !uname.isEmpty && mid > 0 {
                            mentionInfo += "|\(uname)::\(mid)"
                        }
                    }
                    newReplies.append(["Text": reply.1["content"]["message"].string ?? "[加载失败]", "Sender": reply.1["member"]["uname"].string ?? "[加载失败]", "SenderPic": reply.1["member"]["avatar"].string ?? "E", "SenderID": reply.1["member"]["mid"].string ?? "E", "IP": commentIPLocation(reply.1), "Ctime": String(reply.1["ctime"].int ?? 0), "UserAction": String(reply.1["action"].int ?? 0), "Rpid": biliRpidString(reply.1), "Like": String(reply.1["like"].int ?? -1), "EmoteInfo": emoteInfo, "MentionInfo": mentionInfo])
                }
                DispatchQueue.main.async {
                    // 服务端出现了我发的那条（同 SenderID 且时间不早于发出去前 5 分钟），
                    // 就把本地临时插的那条撤掉，换成服务端正式数据
                    if !pendingReplies.isEmpty {
                        pendingReplies.removeAll { pending in
                            let pCtime = Double(pending["Ctime"] ?? "0") ?? 0
                            return newReplies.contains { reply in
                                reply["SenderID"] == pending["SenderID"] &&
                                (Double(reply["Ctime"] ?? "0") ?? 0) >= pCtime - 300
                            }
                        }
                    }
                    replies = newReplies
                    isSenderDetailsPresented = Array(repeating: false, count: newReplies.count + pendingReplies.count)
                }
            }
        }
    }
    struct CommentSendView: View {
        var oid: String
        var type: Int
        var replyRootRpid: String? = nil
        var replyParentRpid: String? = nil
        var replyToName: String? = nil
        /// 发送成功后回调，带回刚发出的正文（楼中楼要先用它立刻本地插入一条，不等接口回落）
        var onSent: ((String) -> Void)? = nil
        @Environment(\.dismiss) private var dismiss
        @AppStorage("DedeUserID") private var dedeUserID = ""
        @AppStorage("DedeUserID__ckMd5") private var dedeUserID__ckMd5 = ""
        @AppStorage("SESSDATA") private var sessdata = ""
        @AppStorage("bili_jct") private var biliJct = ""
        @State private var sendCommentCache = ""
        @State private var isSendingComment = false
        @State private var id = ""
        private var isReplyMode: Bool {
            if let name = replyToName, !name.isEmpty { return true }
            // 兜底：名字没取到也要按回复发，不能发成新的一级评论
            if let parent = replyParentRpid, (Int64(parent) ?? 0) > 0 { return true }
            return false
        }
        var body: some View {
            NavigationStack {
                VStack {
                    if !isSendingComment {
                        Group {
                            if isReplyMode, let name = replyToName {
                                TextField("回复 @\(name)：", text: $sendCommentCache) {
                                    SendComment()
                                }
                            } else {
                                TextField("Comment.send", text: $sendCommentCache) {
                                    SendComment()
                                }
                            }
                        }
                        #if !os(watchOS)
                            .textFieldStyle(.roundedBorder)
                        #endif
                            .submitLabel(.send)
                        NavigationLink(destination: {
                            BiliEmojiPickerView { code in
                                sendCommentCache += code
                            }
                        }, label: {
                            Label("B站表情", systemImage: "face.smiling")
                                .font(.system(size: 13))
                        })
                        .padding(.top, 4)
                        Spacer()
                    } else {
                        ProgressView()
                    }
                }
                .navigationTitle(Text(isReplyMode ? "回复评论" : "发送评论"))
                .padding(.horizontal)
            }
            .onAppear {
                if BiliEmoteStore.cachedItems().isEmpty {
                    BiliEmoteStore.fetch(cookie: "SESSDATA=\(sessdata)") { _ in }
                }
                if Int(oid) == nil, type == 1 {
                    id = String(bv2av(bvid: oid))
                } else {
                    id = oid
                }
            }
        }
        func SendComment() {
            if sendCommentCache == "" { return }
            isSendingComment = true
            let headers: HTTPHeaders = [
                "cookie": "SESSDATA=\(sessdata); buvid3=\(globalBuvid3); buvid4=\(globalBuvid4)",
                "User-Agent": "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
            ]
            var params: [String: String] = [
                "type": String(type),
                "oid": id,
                "message": sendCommentCache,
                "plat": "1",
                "csrf": biliJct
            ]
            // reply/add 是表单接口：root（楼根 rpid）和 parent（被回复的那条 rpid）必须成对有效，
            // 少一个或值是无效的，服务端不报错、直接落成新的一级评论。这里双向兜底补齐。
            let rootValue = replyRootRpid.flatMap { Int($0) } ?? 0
            let parentValue = replyParentRpid.flatMap { Int($0) } ?? 0
            let sentRoot = rootValue > 0 ? rootValue : parentValue
            let sentParent = parentValue > 0 ? parentValue : rootValue
            if sentRoot > 0 { params["root"] = String(sentRoot) }
            if sentParent > 0 { params["parent"] = String(sentParent) }
            if isReplyMode && sentRoot == 0 {
                isSendingComment = false
                tipWithText("回复目标已失效，请重新进入", symbol: "exclamationmark.circle.fill")
                return
            }
            AF.request("https://api.bilibili.com/x/v2/reply/add", method: .post, parameters: params, encoding: URLEncoding.httpBody, headers: headers).response { response in
                isSendingComment = false
                var isOK = false
                var notNested = false
                if let data = response.data, let json = try? JSON(data: data), json["code"].int == 0 {
                    isOK = true
                    // 服务端没接受 root 时 data.root 为 0，说明被当成了新的一级评论
                    if sentRoot > 0 && (json["data"]["root"].int ?? 0) == 0 {
                        notNested = true
                    }
                }
                if isOK {
                    let sentText = sendCommentCache
                    sendCommentCache = ""
                    onSent?(sentText)
                    dismiss()
                    if notNested {
                        tipWithText("已发送，但未归入楼中楼", symbol: "exclamationmark.circle.fill")
                    }
                } else {
                    tipWithText("发送失败，请重试", symbol: "xmark.circle.fill")
                }
            }
        }
    }
}

// MARK: - B 站表情（小黄脸 / 大表情 / 热词）

struct BiliEmoteItem: Codable, Identifiable, Hashable {
    var text: String
    var url: String
    var packageName: String
    var id: String { text }
}

/// B 站表情面板：登录态下 /x/emote/user/panel/web 一次取全量（比常见的截图多得多），
/// 结果写进 UserDefaults，下次开面板直接出图，不用等网络
enum BiliEmoteStore {
    static let cacheKey = "BiliEmotePanelCache"

    // 评论列表里每条正文都会查一次，这里缓存住，不重复解 JSON
    private static var memoItems: [BiliEmoteItem]?
    private static var memoMap: [String: String]?

    static func cachedItems() -> [BiliEmoteItem] {
        if let memoItems = memoItems { return memoItems }
        guard let data = UserDefaults.standard.data(forKey: cacheKey),
              let items = try? JSONDecoder().decode([BiliEmoteItem].self, from: data) else {
            return []
        }
        memoItems = items
        return items
    }

    /// [微笑] -> https://...
    static func cachedUrlMap() -> [String: String] {
        if let memoMap = memoMap { return memoMap }
        var map = [String: String]()
        for item in cachedItems() {
            let name = item.text.replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
            if !name.isEmpty { map[name] = item.url }
        }
        memoMap = map
        return map
    }

    static func save(_ items: [BiliEmoteItem]) {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: cacheKey)
        }
        memoItems = items
        memoMap = nil
    }

    static func fetch(cookie: String, completion: @escaping ([BiliEmoteItem]) -> Void) {
        let headers: HTTPHeaders = [
            "cookie": cookie,
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
            "Referer": "https://www.bilibili.com"
        ]
        requestJSON("https://api.bilibili.com/x/emote/user/panel/web?business=reply", headers: headers) { respJson, isSuccess in
            guard isSuccess, respJson["code"].int == 0 else {
                completion([])
                return
            }
            var items = [BiliEmoteItem]()
            var seen = Set<String>()
            for package in respJson["data"]["packages"] {
                let packageName = package.1["text"].string ?? ""
                for emote in package.1["emote"] {
                    var text = emote.1["text"].string ?? ""
                    var url = emote.1["url"].string ?? ""
                    if url.isEmpty { url = emote.1["gif_url"].string ?? "" }
                    if text.isEmpty || url.isEmpty { continue }
                    if !text.hasPrefix("[") { text = "[\(text)]" }
                    if url.hasPrefix("//") { url = "https:" + url }
                    guard !seen.contains(text) else { continue }
                    seen.insert(text)
                    items.append(BiliEmoteItem(text: text, url: url, packageName: packageName))
                }
            }
            if !items.isEmpty { save(items) }
            completion(items)
        }
    }
}

/// 行内表情图：先按字号缩好再塞进 Text，否则原图尺寸会把行高撑坏
final class BiliEmojiImageLoader {
    static let shared = BiliEmojiImageLoader()
    private let cache = NSCache<NSString, UIImage>()

    func image(for urlString: String, pointSize: CGFloat) async -> UIImage? {
        let key = "\(urlString)#\(Int(pointSize))" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let url = URL(string: urlString) else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        request.setValue("https://www.bilibili.com", forHTTPHeaderField: "Referer")
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let source = UIImage(data: data) else {
            return nil
        }
        // B 站评论区表情只比正文大一点（约 1.25 倍正文）
        let side = pointSize * 1.25
        let target = CGSize(width: side, height: side)
#if os(watchOS)
        // 手表既没有 UIGraphicsImageRenderer 也没有 byPreparingThumbnail，用 CoreGraphics 自己缩。
        // 关键：UIImage(cgImage:) 的 scale 默认是 1，60px 的图会被当作 60pt 塞进 Text，
        // 表情因此被画成正文的两三倍大；这里按「像素 / 逻辑尺寸」把 scale 标回去。
        let pixelSide = Int(side * 3)
        guard let cg = source.cgImage,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: pixelSide, height: pixelSide, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: CGFloat(pixelSide), height: CGFloat(pixelSide)))
        guard let scaled = ctx.makeImage() else { return nil }
        let image = UIImage(cgImage: scaled, scale: CGFloat(pixelSide) / side, orientation: .up)
#else
        let renderer = UIGraphicsImageRenderer(size: target)
        let image = renderer.image { _ in
            source.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
        }
#endif
        cache.setObject(image, forKey: key)
        return image
    }
}

/// B 站评论里 @用户名的颜色（淡蓝），和正文区分开、提示可点
let BiliMentionColor = Color(hex: 0x00AEEC)

/// 评论正文：把 [表情名] 换回 B 站表情图，纯文字部分原样保留，@用户名可点
struct BiliEmojiText: View {
    var text: String
    var fontSize: CGFloat
    var emoteInfo: String = ""
    /// 正文里 @ 到的用户，格式 "|名字::mid|名字::mid"
    var mentionInfo: String = ""
    var lineLimit: Int = 1000
    /// 字重：评论正文用粗体，动态正文沿用系统常规字重
    var fontWeight: Font.Weight = .bold
    /// 拼在正文末尾的收尾文字（例如「…全文」），与表情图排在同一段文本里
    var trailingText: Text? = nil
    @State private var images = [String: UIImage]()

    var body: some View {
        composed
            .font(.system(size: fontSize, weight: fontWeight))
            .lineLimit(lineLimit)
            .tint(BiliMentionColor)
            .task(id: text + emoteInfo) {
                await loadImages()
            }
    }

    private var emoteUrlMap: [String: String] {
        var map = BiliEmoteStore.cachedUrlMap()
        for entry in emoteInfo.components(separatedBy: "|") {
            let parts = entry.components(separatedBy: "::")
            guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { continue }
            var url = parts[1]
            if url.hasPrefix("//") { url = "https:" + url }
            map[parts[0]] = url
        }
        return map
    }

    /// @ 到的用户：名字 → mid
    private var mentionMap: [String: String] {
        var map = [String: String]()
        for entry in mentionInfo.components(separatedBy: "|") {
            let parts = entry.components(separatedBy: "::")
            guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { continue }
            map[parts[0]] = parts[1]
        }
        return map
    }
    /// 正文切片：(文本, 表情图 url, @ 用户 mid)，后两项只会占其一
    private var segments: [(String, String?, String?)] {
        let emoteMap = emoteUrlMap
        let mentions = mentionMap
        // 名字长的优先，避免「@小王」抢走「@小王同学」
        let names = mentions.keys.sorted { $0.count > $1.count }
        var result = [(String, String?, String?)]()
        var pending = ""
        var rest = Substring(text)
        func flushPending() {
            guard !pending.isEmpty else { return }
            for piece in emotePieces(pending, map: emoteMap) {
                result.append((piece.0, piece.1, nil))
            }
            pending = ""
        }
        while !rest.isEmpty {
            if rest.first == "@", let hit = names.first(where: { rest.hasPrefix("@" + $0) }), let uid = mentions[hit] {
                flushPending()
                result.append(("@" + hit, nil, uid))
                rest = rest.dropFirst(1 + hit.count)
            } else {
                pending.append(rest.removeFirst())
            }
        }
        flushPending()
        return result
    }
    /// 纯文字按 [表情名] 切成 文本 / 表情
    private func emotePieces(_ text: String, map: [String: String]) -> [(String, String?)] {
        var result = [(String, String?)]()
        var plain = ""
        var rest = Substring(text)
        while let start = rest.firstIndex(of: "[") {
            guard let end = rest[start...].firstIndex(of: "]") else { break }
            let name = String(rest[rest.index(after: start)..<end])
            let before = String(rest[rest.startIndex..<start])
            if name.count <= 16, let url = map[name] {
                plain += before
                if !plain.isEmpty {
                    result.append((plain, nil))
                    plain = ""
                }
                result.append((name, url))
            } else {
                plain += before + "[" + name + "]"
            }
            rest = rest[rest.index(after: end)...]
        }
        plain += String(rest)
        if !plain.isEmpty { result.append((plain, nil)) }
        return result
    }

    private var composed: Text {
        var result = Text("")
        for segment in segments {
            if let uid = segment.2 {
                result = result + mentionText(name: segment.0, uid: uid)
            } else if let url = segment.1, let image = images[url] {
                // 行内表情：Text 里的图片是「底边贴基线」画的，表情又比正文大一号，会整体浮上去。
                // 这里补一个基线偏移，让表情中心对上文字中心（0.44 em ≈ 汉字视觉中心到基线的距离）
                let emoteSide = image.size.height
                let emoteOffset = fontSize * 0.44 - emoteSide / 2
                result = result + Text(Image(uiImage: image)).baselineOffset(emoteOffset)
            } else if segment.1 != nil {
                result = result + Text("[\(segment.0)]")
            } else {
                result = result + Text(segment.0)
            }
        }
        if let trailingText {
            result = result + trailingText
        }
        return result
    }

    /// @用户名：淡蓝色 + 自定义 link，点了交给外层 openURL 拦下来跳主页
    private func mentionText(name: String, uid: String) -> Text {
        var attr = AttributedString(name)
        attr.foregroundColor = BiliMentionColor
        if let url = URL(string: "karibili://user/\(uid)") {
            attr.link = url
        }
        return Text(attr)
    }

    private func loadImages() async {
        var pending = [String]()
        for segment in segments {
            if let url = segment.1, images[url] == nil, !pending.contains(url) {
                pending.append(url)
            }
        }
        guard !pending.isEmpty else { return }
        var loaded = images
        for url in pending {
            if let image = await BiliEmojiImageLoader.shared.image(for: url, pointSize: fontSize) {
                loaded[url] = image
            }
        }
        if loaded.count != images.count {
            images = loaded
        }
    }
}

/// 表情选择面板：拉全量后平铺成 5 列网格，点一下把 [表情名] 插进输入框
struct BiliEmojiPickerView: View {
    var onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("SESSDATA") private var sessdata = ""
    @State private var emotes = [BiliEmoteItem]()
    @State private var isLoading = false

    var body: some View {
        Group {
            if emotes.isEmpty {
                if isLoading {
                    ProgressView()
                } else {
                    VStack(spacing: 6) {
                        Text("表情加载失败")
                            .font(.system(size: 12))
                        Button("重试") {
                            load(forceReload: true)
                        }
                    }
                }
            } else {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 5), spacing: 4) {
                        ForEach(emotes) { emote in
                            Button(action: {
                                onPick(emote.text)
                                dismiss()
                            }, label: {
                                WebImage(url: URL(string: emote.url), options: [.progressiveLoad])
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 26, height: 26)
                            })
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 2)
                }
            }
        }
        .navigationTitle("B站表情")
        .onAppear {
            load()
        }
    }

    private func load(forceReload: Bool = false) {
        let cached = BiliEmoteStore.cachedItems()
        if !cached.isEmpty, !forceReload {
            emotes = cached
            return
        }
        if isLoading { return }
        isLoading = true
        BiliEmoteStore.fetch(cookie: "SESSDATA=\(sessdata)") { items in
            DispatchQueue.main.async {
                isLoading = false
                if !items.isEmpty {
                    emotes = items
                } else if emotes.isEmpty {
                    emotes = cached
                }
            }
        }
    }
}

struct BiliCommentLike: Codable {
    var type: Int
    let oid: String
    let rpid: Int64
    let action: Int
    let csrf: String
}

struct BiliSubmitComment: Codable {
    var type: Int
    let oid: String
    var root: Int?
    var parent: Int?
    let message: String
    let csrf: String
}

/// B 站手机端评论区的时间显示规则
func biliCommentTimeText(_ ctime: String) -> String {
    guard let ts = Int(ctime), ts > 0 else { return "" }
    let date = Date(timeIntervalSince1970: TimeInterval(ts))
    let now = Date()
    let interval = now.timeIntervalSince(date)
    if interval < 0 { return "" }
    if interval < 60 { return "刚刚" }
    if interval < 3600 { return "\(Int(interval / 60))分钟前" }
    let calendar = Calendar.current
    if calendar.isDateInToday(date) { return "\(Int(interval / 3600))小时前" }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "zh_CN")
    if calendar.isDateInYesterday(date) {
        formatter.dateFormat = "HH:mm"
        return "昨天 \(formatter.string(from: date))"
    }
    let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
    if days < 7 { return "\(days)天前" }
    formatter.dateFormat = calendar.component(.year, from: date) == calendar.component(.year, from: now) ? "MM-dd" : "yyyy-MM-dd"
    return formatter.string(from: date)
}

struct CommentsView_Previews: PreviewProvider {
    static var previews: some View {
        CommentsView(oid: "1tV4y1379v")
    }
}

/// 评论 / 楼中楼的 IP 属地：B站有时放 reply_control.location，有时放 member.location
func commentIPLocation(_ json: JSON) -> String {
    var found = ""
    if let s = json["reply_control"]["location"].string, !s.isEmpty {
        found = s
    } else if let s = json["member"]["location"].string, !s.isEmpty {
        found = s
    } else if let s = json["content"]["location"].string, !s.isEmpty {
        found = s
    }
    // 用户资料接口（acc/info、card、app space）实测都不下发属地，只有评论里带着，
    // 那就在这里把「谁在哪」记下来，之后从推荐/动态/视频页进主页也能把这行补上
    if !found.isEmpty {
        let mid = json["member"]["mid"].string ?? String(json["member"]["mid"].int64Value)
        if !mid.isEmpty, mid != "0" {
            var cache = UserDefaults.standard.dictionary(forKey: "IPLocationCache") as? [String: String] ?? [:]
            if cache[mid] != found {
                if cache.count >= 800 { cache.removeAll() }
                cache[mid] = found
                UserDefaults.standard.set(cache, forKey: "IPLocationCache")
            }
        }
    }
    return found
}

/// 评论行的长按动作：先长按呼出删除键（可删的行），继续按住更久才打开回复。
/// 两档时长刻意分开，避免「想划到右边页面」时误触删除，也避免「想删」时弹出回复框。
private struct CommentPressActions: ViewModifier {
    /// 这一行能不能删；不能删的行只保留「长按回复」
    var canArmDelete: Bool
    /// 长按多久算「进入删除态」
    var armAfter: Double
    /// 长按多久算「打开回复」
    var replyAfter: Double
    var onArm: () -> Void
    var onReply: () -> Void
    @Binding var isPressing: Bool
    @Binding var replyTask: DispatchWorkItem?

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 17.0, watchOS 10.0, *) {
            content.onLongPressGesture(minimumDuration: canArmDelete ? armAfter : replyAfter,
                                       maximumDistance: 12,
                                       perform: {
                if canArmDelete {
                    onArm()
                    scheduleReply()
                } else {
                    onReply()
                }
            }, onPressingChanged: { pressing in
                isPressing = pressing
                if !pressing {
                    replyTask?.cancel()
                    replyTask = nil
                }
            })
        } else {
            content.onLongPressGesture(minimumDuration: canArmDelete ? armAfter : replyAfter) {
                if canArmDelete {
                    onArm()
                    replyTask?.cancel()
                    replyTask = nil
                } else {
                    onReply()
                }
            }
        }
    }

    private func scheduleReply() {
        replyTask?.cancel()
        let work = DispatchWorkItem {
            replyTask = nil
            if isPressing {
                onReply()
            }
        }
        replyTask = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.05, replyAfter - armAfter), execute: work)
    }
}

/// 评论行的删除态（手表端）：长按才滑出右侧红色卡槽，点卡槽才真的删。
/// 不用系统 swipeActions，因为它和外层 TabView 的左滑翻页抢手势，
/// 一划评论就把右边的页面（视频页 / 相关推荐）一起带过去。
struct CommentSwipeDeleteModifier: ViewModifier {
    var canDelete: Bool
    var onDelete: () -> Void
    var onReply: () -> Void

    @Environment(\.kariSwipeGuard) private var swipeGuard

    @State private var isOpen = false
    @State private var isPressing = false
    /// 这一次长按里碰过删除键（呼出过）：本次长按就不再允许进入回复
    @State private var armedThisPress = false
    @State private var replyTask: DispatchWorkItem?

    /// 红色卡槽宽度
    private var revealWidth: CGFloat { 62 }
    /// 长按进入删除态（要短于 replyAfter）
    private var armAfter: Double { 0.28 }
    /// 长按打开回复（三档里最长）
    private var replyAfter: Double { 0.78 }

    @ViewBuilder
    func body(content: Content) -> some View {
        if canDelete {
            ZStack(alignment: .trailing) {
                // 卡片跟着左划后，它原来的位置留一块同尺寸同圆角的阴影。
                // 这一块常驻、只动透明度：List 行里 if 插入的 transition 在 watchOS 上
                // 经常不播动画，看着就是「啪一下出现」
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Color.black.opacity(0.30))
                    .overlay {
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.06), lineWidth: 0.6)
                    }
                    .opacity(isOpen ? 1 : 0)
                    .allowsHitTesting(false)
                content
                    .offset(x: isOpen ? -revealWidth : 0)
                    .animation(.spring(response: 0.34, dampingFraction: 0.84), value: isOpen)
                    .modifier(CommentPressActions(canArmDelete: true,
                                                  armAfter: armAfter,
                                                  replyAfter: replyAfter,
                                                  // 删除键已经呼出时，再长按一次就把它收回：呼出/收回是同一个动作
                                                  onArm: {
                        toggleRow()
                        // 长按一旦碰过删除键，这一次长按就只做删除态的开关
                        armedThisPress = true
                    },
                                                  onReply: {
                        // 删除键在这次长按里出现过：只收拾删除态，不进回复
                        // （必须先判断再 closeRow —— closeRow 自己会把 armedThisPress 清掉）
                        if armedThisPress {
                            closeRow()
                            return
                        }
                        closeRow()
                        onReply()
                    },
                                                  isPressing: $isPressing,
                                                  replyTask: $replyTask))
                    // 删除键弹出时，卡片本体整块不接点击：头像/名字不跳主页、
                    // 楼中楼预览不跳楼中楼、正文不展开、长按不弹回复
                    .allowsHitTesting(!isOpen)
                    // 卡片上盖一层只接「点击」的透明层：点一下卡片就收起删除键。
                    // 只在打开时存在，收起后不留命中区，列表照常能滑；
                    // 红色删除卡槽挂在更后面的一层，仍然优先吃点击
                    .overlay {
                        if isOpen {
                            Color.clear
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    if !swipeGuard.isSwiping {
                                        closeRow()
                                    }
                                }
                        }
                    }
            }
            .onChange(of: isPressing) { _, pressing in
                // 松手就把「本次长按碰过删除键」清掉，下一行长按回复照常可用
                if !pressing { armedThisPress = false }
            }
            // deleteV3：红色卡槽挂在这一层的最上面，宽度就是露出来的那 62pt。
            // 以前它垫在卡片下面，卡片左移后的命中区/覆盖层会把红键吃掉，
            // 点下去被当成「收起」，删除请求根本没发出去。
            // 红槽同样常驻，靠透明度/位移显隐（它自己带 spring 动画）
            .overlay(alignment: .trailing) {
                deleteSlot
            }
            .animation(.spring(response: 0.34, dampingFraction: 0.84), value: isOpen)
            // 翻到别的分页（视频 / 相关推荐）时，删除态自动收回，复用同一套 spring 动画
            // 用 notifications 异步序列而不是 Combine 的 publisher，CommentsView 没 import Combine
            .task {
                for await _ in NotificationCenter.default.notifications(named: .kariWatchPageChanged) {
                    // 没呼出删除态、也没在长按时不做任何状态写入，
                    // 避免快速连续翻页时每条评论都跟着起一次 withAnimation
                    if isOpen || isPressing || armedThisPress || replyTask != nil {
                        closeRow()
                    }
                }
            }
        } else {
            content
                .modifier(CommentPressActions(canArmDelete: false,
                                              armAfter: armAfter,
                                              replyAfter: replyAfter,
                                              onArm: {},
                                              onReply: { onReply() },
                                              isPressing: $isPressing,
                                              replyTask: $replyTask))
        }
    }

    /// 露出的红色删除卡槽：渐变红 + 内侧高光描边 + 图标弹入，和评论行分层
    private var deleteSlot: some View {
        Button(action: {
            guard !swipeGuard.isSwiping else { return }
            closeRow()
            onDelete()
        }, label: {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 1.00, green: 0.38, blue: 0.40),
                                                  Color(red: 0.83, green: 0.12, blue: 0.19)],
                                         startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.7)
                Image(systemName: "xmark.bin.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: Color.black.opacity(0.35), radius: 1.5, y: 1)
                    .scaleEffect(isOpen ? 1 : 0.55)
                    .opacity(isOpen ? 1 : 0)
                    .animation(.spring(response: 0.30, dampingFraction: 0.66).delay(0.05), value: isOpen)
                    .allowsHitTesting(false)
            }
            .frame(width: revealWidth - 8)
            .frame(maxHeight: .infinity)
        })
        .buttonStyle(.plain)
        .padding(.vertical, 4)
        .shadow(color: Color.black.opacity(0.28), radius: 3, x: -1, y: 0)
        .opacity(isOpen ? 1 : 0)
        .offset(x: isOpen ? 0 : 6)
        .allowsHitTesting(isOpen)
        .animation(.spring(response: 0.34, dampingFraction: 0.84), value: isOpen)
    }

    /// 呼出/收起共用的过渡：和卡片位移、红槽出现保持同一套 spring
    private var revealAnimation: Animation { .spring(response: 0.34, dampingFraction: 0.84) }

    private func openRow() {
        if !isOpen {
            #if os(watchOS)
            WKInterfaceDevice.current().play(.click)
            #endif
        }
        withAnimation(revealAnimation) { isOpen = true }
    }

    /// 长按同一个动作 toggle：没打开就呼出，已打开就收回。
    /// 收回时不能走 closeRow —— 它会把 isPressing 清掉、取消 replyTask，
    /// 手指还按着的那一下就没法继续长按进入回复了
    private func toggleRow() {
        if isOpen {
            #if os(watchOS)
            WKInterfaceDevice.current().play(.click)
            #endif
            withAnimation(revealAnimation) { isOpen = false }
        } else {
            openRow()
        }
    }

    private func closeRow() {
        withAnimation(revealAnimation) { isOpen = false }
        armedThisPress = false
        // deleteV3：长按的按压状态一起清掉，避免收起来之后还留着一个「按住中」
        isPressing = false
        replyTask?.cancel()
        replyTask = nil
    }
}

extension Notification.Name {
    /// 手表端视频详情左右翻页（视频 / 评论 / 相关推荐）发生变化
    static let kariWatchPageChanged = Notification.Name("kariWatchPageChanged")
}

/// deleteV3：删除态打开时，点卡片本体收起。
/// 收起状态下这个修饰器什么都不挂，列表滑动不被任何透明层挡着。
private struct CommentTapToClose: ViewModifier {
    var enabled: Bool
    var action: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content
                .contentShape(Rectangle())
                .onTapGesture(perform: action)
        } else {
            content
        }
    }
}

/// cardFullBleedWider：把滚动容器自带的左右内容边距清零。
/// watchOS 的 ScrollView 默认还会在内容两侧留一圈，只靠外层 padding(.horizontal, 0)
/// 卡片仍然吃不满屏宽，差的就是这一圈。
private struct CommentScrollZeroMargins: ViewModifier {
    func body(content: Content) -> some View {
        if #available(watchOS 10.0, iOS 17.0, *) {
            content.contentMargins(.horizontal, 0, for: .scrollContent)
        } else {
            content
        }
    }
}
