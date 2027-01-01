//
//
//  ResponseModels.swift
//  DarockBili
//
//  Created by memz233 on 10/19/24.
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

import Foundation
import SwiftyJSON

struct UserInfo: Identifiable {
    let id: Int64
    let sex: String
    let level: Int
    let coins: Double
    let face: String
    let vip: VIPDetail?
    let birthday: String
    let official: OfficialDetail
    let name: String
    let sign: String
    let levelCurrentExp: Int
    let levelNextExp: Int
    let ipLocation: String
    /// 硬核会员：Lv6 徽章后面要带⚡
    let isSeniorMember: Bool
    
    /// 属地字段名各接口/版本不一（ip_location / location / ip_region），递归取第一个非空值，
    /// 都没有就返回空串，UI 那边会自动不占位。
    static func parseIPLocation(_ json: JSON) -> String {
        var found = ""
        func walk(_ node: JSON, depth: Int) {
            guard found.isEmpty, depth <= 4 else { return }
            if let dict = node.dictionary {
                for (key, value) in dict {
                    let k = key.lowercased()
                    if k == "ip_location" || k == "location" || k == "ip_region" {
                        if let str = value.string, !str.isEmpty {
                            found = str
                            return
                        }
                    }
                    walk(value, depth: depth + 1)
                }
            } else if let arr = node.array {
                for item in arr { walk(item, depth: depth + 1) }
            }
        }
        walk(json["data"], depth: 0)
        if found.isEmpty { return "" }
        if found.hasPrefix("IP属地") { return found }
        return "IP属地：\(found)"
    }

    /// next_exp 正常是整数，满级（Lv6）时接口返回字符串 "--"，统一转成 Int
    static func parseIntExp(_ json: JSON) -> Int? {
        if let value = json.int { return value }
        if let value = json.string { return Int(value) }
        return nil
    }
    
    init(json: JSON) {
        self.id = json["data"]["mid"].int64Value
        self.sex = json["data"]["sex"].string/
        self.level = json["data"]["level"].int ?? 0
        self.coins = json["data"]["coins"].double ?? -1
        self.face = json["data"]["face"].string/
        if json["data"]["vip"].dictionary != nil {
            self.vip = .init(json: json["data"]["vip"])
        } else {
            self.vip = nil
        }
        self.birthday = json["data"]["birthday"].string ?? "01-01"
        self.official = .init(json: json["data"]["official"])
        self.name = json["data"]["name"].string/
        self.sign = json["data"]["sign"].string/
        self.levelCurrentExp = json["data"]["level_info"]["current_exp"].int
            ?? json["data"]["level_exp"]["current_exp"].int
            ?? json["data"]["space"]["level_info"]["current_exp"].int
            ?? json["data"]["card"]["level_info"]["current_exp"].int
            ?? 0
        self.levelNextExp = UserInfo.parseIntExp(json["data"]["level_info"]["next_exp"])
            ?? UserInfo.parseIntExp(json["data"]["level_exp"]["next_exp"])
            ?? UserInfo.parseIntExp(json["data"]["space"]["level_info"]["next_exp"])
            ?? UserInfo.parseIntExp(json["data"]["card"]["level_info"]["next_exp"])
            ?? 0
        self.ipLocation = UserInfo.parseIPLocation(json)
        self.isSeniorMember = (json["data"]["is_senior_member"].int
            ?? json["data"]["card"]["is_senior_member"].int
            ?? 0) == 1
    }
    
    struct VIPDetail {
        let label: Label
        
        init(json: JSON) {
            self.label = .init(json: json["label"])
        }
        
        struct Label {
            let text: String
            
            init(json: JSON) {
                self.text = json["text"].string/
            }
        }
    }
    struct OfficialDetail {
        let title: String
        let desc: String
        let role: Int
        let type: Int
        
        init(json: JSON) {
            self.title = json["title"].string/
            self.desc = json["desc"].string/
            self.role = json["role"].int ?? 0
            self.type = json["type"].int ?? 0
        }
    }
}

struct UserRelation {
    let following: Int
    let follower: Int
    
    init(json: JSON) {
        self.following = json["following"].int ?? -1
        self.follower = json["follower"].int ?? -1
    }
}
