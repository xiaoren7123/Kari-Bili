//
//
//  FeedbackView.swift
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
import DarockFoundation
#if os(watchOS)
import Cepheus
#endif

/// 本地保存的反馈记录。提交请求发往自建 Worker（/bili/feedback），不再使用 RadarKit。
struct KariFeedbackRecord: Codable, Identifiable {
    let id: String
    let title: String
    let content: String
    let createdAt: Date
}

enum KariFeedbackStore {
    private static let key = "KariFeedbackRecords"

    static func load() -> [KariFeedbackRecord] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let records = try? JSONDecoder().decode([KariFeedbackRecord].self, from: data) else {
            return []
        }
        return records
    }

    static func save(_ records: [KariFeedbackRecord]) {
        if let data = try? JSONEncoder().encode(records) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func append(_ record: KariFeedbackRecord) {
        var records = load()
        records.append(record)
        save(records)
    }
}

struct FeedbackView: View {
    @State private var feedbacks = [KariFeedbackRecord]()

    var body: some View {
        List {
            Section {
                NavigationLink(destination: { NewFeedbackView(onSubmitted: { _ in
                    feedbacks = KariFeedbackStore.load()
                }) }, label: {
                    Label("新增反馈", systemImage: "square.and.pencil")
                })
            }
            Section {
                if feedbacks.isEmpty {
                    Text("还没有提交过反馈")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(feedbacks) { feedback in
                        NavigationLink(destination: { FeedbackDetailView(record: feedback) }, label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(feedback.title)
                                    .font(.system(size: 13))
                                    .lineLimit(2)
                                Text("已提交")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                        })
                    }
                }
            } header: {
                Text("我的反馈")
            }
        }
        .navigationTitle("反馈")
        .onAppear {
            feedbacks = KariFeedbackStore.load()
        }
    }
}

private struct NewFeedbackView: View {
    let onSubmitted: (KariFeedbackRecord) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var titleInput = ""
    @State private var contentInput = ""
    @State private var isSubmitting = false

    var body: some View {
        List {
            Section {
                #if os(watchOS)
                CepheusKeyboard(input: $titleInput, prompt: "一句话说明问题", CepheusIsEnabled: true, aboutLinkIsHidden: true)
                #else
                TextField("一句话说明问题", text: $titleInput)
                #endif
            } header: {
                Text("标题")
            }
            Section {
                #if os(watchOS)
                CepheusKeyboard(input: $contentInput, prompt: "详细描述", CepheusIsEnabled: true, aboutLinkIsHidden: true)
                #else
                TextField("详细描述", text: $contentInput, axis: .vertical)
                #endif
            } header: {
                Text("描述")
            }
            Section {
                Button(action: {
                    submitFeedback()
                }, label: {
                    if isSubmitting {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                    } else {
                        Text("提交")
                    }
                })
                .disabled(titleInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || contentInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSubmitting)
            }
        }
        .navigationTitle("新增反馈")
    }

    private func submitFeedback() {
        let title = titleInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let content = contentInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !content.isEmpty else { return }
        isSubmitting = true
        let body = "标题：\(title)\n\n\(content)"
        kariRequestAPI("/bili/feedback", method: .post, body: body) { respStr, isSuccess in
            let feedbackId = respStr.trimmingCharacters(in: .whitespacesAndNewlines)
            if isSuccess && !feedbackId.isEmpty {
                let record = KariFeedbackRecord(id: feedbackId, title: title, content: content, createdAt: Date())
                KariFeedbackStore.append(record)
                onSubmitted(record)
                tipWithText("已提交", symbol: "checkmark.circle.fill")
                dismiss()
            } else {
                tipWithText("提交时出错，请稍后再试", symbol: "xmark.circle.fill")
            }
            isSubmitting = false
        }
    }
}

private struct FeedbackDetailView: View {
    let record: KariFeedbackRecord

    var body: some View {
        List {
            Section {
                Text(record.title)
            } header: {
                Text("标题")
            }
            Section {
                Text("已提交")
            } header: {
                Text("状态")
            }
            Section {
                Text(record.id)
                    .font(.system(size: 11))
            } header: {
                Text("反馈编号")
            }
            Section {
                Text(record.createdAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.system(size: 11))
            } header: {
                Text("提交时间")
            }
            Section {
                Text(record.content)
                    .font(.system(size: 12))
            } header: {
                Text("内容")
            }
        }
        .navigationTitle("反馈详情")
    }
}

extension Data {
    struct HexEncodingOptions: OptionSet {
        let rawValue: Int
        static let upperCase = HexEncodingOptions(rawValue: 1 << 0)
    }

    func hexEncodedString(options: HexEncodingOptions = []) -> String {
        let format = options.contains(.upperCase) ? "%02hhX" : "%02hhx"
        return self.map { String(format: format, $0) }.joined()
    }
}
