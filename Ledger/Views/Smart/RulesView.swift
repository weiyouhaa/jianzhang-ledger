import SwiftUI
import SwiftData

/// 记账规则：查看 / 编辑 / 删除学习到的商户规则，添加手动关键词规则
struct RulesView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \CategoryRule.updatedAt, order: .reverse) private var rules: [CategoryRule]
    @Query(sort: \LedgerCategory.sortOrder) private var categories: [LedgerCategory]
    @Query(sort: \LedgerAccount.sortOrder) private var accounts: [LedgerAccount]
    @AppStorage(RuleStore.learnKey) private var learnEnabled = true

    @State private var editorTarget: EditorTarget?
    @State private var pendingDelete: CategoryRule?
    @State private var searchText = ""
    @State private var kindFilter = 0   // 0 全部 1 支出 2 收入

    enum EditorTarget: Identifiable {
        case new
        case edit(CategoryRule)
        var id: String {
            switch self {
            case .new: return "new"
            case .edit(let r): return r.id.uuidString
            }
        }
    }

    private func filtered(_ list: [CategoryRule]) -> [CategoryRule] {
        var base = list
        if kindFilter == 1 {
            base = base.filter { r in
                let k = r.kind ?? categories.first(where: { $0.id.uuidString == r.categoryID })?.kind
                return k == .expense
            }
        } else if kindFilter == 2 {
            base = base.filter { r in
                let k = r.kind ?? categories.first(where: { $0.id.uuidString == r.categoryID })?.kind
                return k == .income
            }
        }
        let q = searchText.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return base }
        return base.filter { $0.displayName.localizedCaseInsensitiveContains(q) || $0.keyword.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        let manual = filtered(rules.filter { !$0.isLearned })
        let learned = filtered(rules.filter(\.isLearned))
        let totalHits = rules.reduce(0) { $0 + $1.hitCount }
        let validCatIDs = Set(categories.map { $0.id.uuidString })
        let brokenRules = rules.filter { !$0.categoryID.isEmpty && !validCatIDs.contains($0.categoryID) }
        let disabledRules = rules.filter { !$0.isEnabled }
        ThemedList {
            Section {
                Toggle(isOn: $learnEnabled) {
                    Label("自动记住商户分类", systemImage: "brain.head.profile")
                }
                if !rules.isEmpty {
                    Picker("筛选类型", selection: $kindFilter.animation(.snappy(duration: 0.22))) {
                        Text("全部（\(rules.count)）").tag(0)
                        Text("支出规则").tag(1)
                        Text("收入规则").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: kindFilter) { _, _ in ReceiptHaptics.selection() }
                }
                if !brokenRules.isEmpty {
                    Button(role: .destructive) {
                        ReceiptHaptics.success()
                        withAnimation(.snappy(duration: 0.24)) {
                            for r in brokenRules { context.delete(r) }
                            try? context.save()
                        }
                    } label: {
                        Label("清理 \(brokenRules.count) 条分类已删除的失效规则", systemImage: "trash.slash")
                            .font(.ui(.caption).weight(.semibold))
                    }
                    .accessibilityIdentifier("rules-clean-broken")
                }
                if !disabledRules.isEmpty {
                    Button {
                        ReceiptHaptics.success()
                        withAnimation(.snappy(duration: 0.24)) {
                            for r in disabledRules { r.isEnabled = true }
                            try? context.save()
                        }
                    } label: {
                        Label("一键恢复启用 \(disabledRules.count) 条停用规则", systemImage: "play.circle.fill")
                            .font(.ui(.caption).weight(.semibold))
                            .foregroundStyle(Color.themeAccent)
                    }
                    .accessibilityIdentifier("rules-enable-all")
                }
            } footer: { ThemedSectionFooter {
                Text("记账或修改记录时，记住「商户 → 分类 / 账户」。之后识图记账、快捷指令和账单导入会优先按规则分类，比关键词猜测更准。"
                     + (totalHits > 0 ? " 已累计自动命中 \(totalHits) 次。" : ""))
            } }

            Section {
                ForEach(manual) { rule in row(rule) }
                Button {
                    editorTarget = .new
                } label: {
                    Label("添加关键词规则", systemImage: "plus.circle.fill")
                }
            } header: { ThemedSectionHeader {
                Text("关键词规则")
            } } footer: { ThemedSectionFooter {
                Text("商户名或备注包含关键词即套用，关键词越长越优先。")
            } }

            Section {
                if learned.isEmpty {
                    Text(searchText.isEmpty ? "还没有学习到的商户。记几笔带商户的账后会出现在这里。" : "没有匹配的规则")
                        .font(.ui(.subheadline))
                        .foregroundStyle(.secondary)
                }
                ForEach(learned) { rule in row(rule) }
            } header: { ThemedSectionHeader {
                Text("已记住的商户（\(rules.filter(\.isLearned).count)）")
            } }
        }
        .searchable(text: $searchText, prompt: "搜索商户或关键词")
        .navigationTitle("记账规则")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editorTarget) { target in
            switch target {
            case .new: RuleEditorView(rule: nil)
            case .edit(let r): RuleEditorView(rule: r)
            }
        }
        // 列表左滑删除 → alert（iOS 26 下不会锚到屏幕顶部）
        .alert("删除这条规则？", isPresented: deleteBinding, presenting: pendingDelete) { rule in
            Button("删除", role: .destructive) {
                context.delete(rule)
                try? context.save()
            }
            Button("取消", role: .cancel) {}
        } message: { rule in
            Text("\(summary(rule))\n已记的账不受影响。")
        }
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }

    private func summary(_ rule: CategoryRule) -> String {
        let name = rule.displayName.isEmpty ? rule.keyword : rule.displayName
        return "\(name) → " + target(rule)
    }

    private func target(_ rule: CategoryRule) -> String {
        var parts: [String] = []
        if let c = categories.first(where: { $0.id.uuidString == rule.categoryID }) { parts.append(c.name) }
        else if rule.categoryID.isEmpty { parts.append(rule.kind?.title ?? "不改分类") }
        else { parts.append("分类已删除") }
        if let a = accounts.first(where: { $0.id.uuidString == rule.accountID }) { parts.append(a.name) }
        return parts.joined(separator: " · ")
    }

    private func row(_ rule: CategoryRule) -> some View {
        let category = categories.first(where: { $0.id.uuidString == rule.categoryID })
        return Button {
            editorTarget = .edit(rule)
        } label: {
            HStack(spacing: 12) {
                CategoryIcon(icon: category?.icon ?? "tag.fill", color: category?.color ?? .gray, size: 34)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(rule.displayName.isEmpty ? rule.keyword : rule.displayName)
                            .font(.ui(.body))
                            .foregroundStyle(rule.isEnabled ? Color.primary : Color.secondary)
                        if !rule.isLearned {
                            Text("关键词").font(.ui(.caption2)).padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(Color.themeAccent.opacity(0.15)))
                        }
                        if !rule.isEnabled {
                            Text("已停用").font(.ui(.caption2)).foregroundStyle(.secondary)
                        }
                    }
                    Text("→ " + target(rule))
                        .font(.ui(.caption))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if rule.hitCount > 0 {
                    Text("用过 \(rule.hitCount) 次")
                        .font(.ui(.caption2))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .tint(.primary)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) { pendingDelete = rule } label: { Label("删除", systemImage: "trash") }
            Button {
                rule.isEnabled.toggle()
                try? context.save()
            } label: {
                Label(rule.isEnabled ? "停用" : "启用", systemImage: rule.isEnabled ? "pause.circle" : "play.circle")
            }
            .tint(.orange)
        }
    }
}

/// 新建 / 编辑规则
struct RuleEditorView: View {
    let rule: CategoryRule?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \LedgerCategory.sortOrder) private var categories: [LedgerCategory]
    @Query(sort: \LedgerAccount.sortOrder) private var accounts: [LedgerAccount]

    @State private var keyword = ""
    @State private var kind: RecordKind = .expense
    @State private var categoryID: UUID?
    @State private var accountID: UUID?
    @State private var isEnabled = true
    @State private var showDelete = false
    @State private var didLoad = false

    private var isLearned: Bool { rule?.isLearned ?? false }

    var body: some View {
        NavigationStack {
            ThemedForm {
                Section {
                    TextField(isLearned ? "商户名" : "关键词，如：高速、医保、工资", text: $keyword)
                    Picker("类型", selection: $kind) {
                        Text("支出").tag(RecordKind.expense)
                        Text("收入").tag(RecordKind.income)
                    }
                    .pickerStyle(.segmented)
                } footer: { ThemedSectionFooter {
                    Text(isLearned ? "按商户名模糊匹配（去掉分店、公司后缀后比较）。" : "商户名或备注包含这个关键词时套用。")
                } }
                Section {
                    Picker("分类", selection: $categoryID) {
                        ForEach(categories.filter { $0.kind == kind }) { c in
                            Label(c.name, systemImage: c.icon).tag(UUID?.some(c.id))
                        }
                    }
                    Picker("账户", selection: $accountID) {
                        Text("不指定").tag(UUID?.none)
                        ForEach(accounts.filter { !$0.isArchived || $0.id == accountID }) { a in
                            Label(a.name, systemImage: a.iconName).tag(UUID?.some(a.id))
                        }
                    }
                    Toggle("启用", isOn: $isEnabled)
                } header: { ThemedSectionHeader { Text("套用") } }
                if let rule {
                    Section {
                        if rule.hitCount > 0 {
                            LabeledContent("命中次数", value: "\(rule.hitCount)")
                        }
                        LabeledContent("更新时间", value: DateText.monthDayTime.string(from: rule.updatedAt))
                    }
                    Section {
                        Button("删除这条规则", role: .destructive) { showDelete = true }
                            .frame(maxWidth: .infinity)
                            .confirmationDialog("删除这条规则？", isPresented: $showDelete, titleVisibility: .visible) {
                                Button("删除", role: .destructive) {
                                    context.delete(rule)
                                    try? context.save()
                                    dismiss()
                                }
                                Button("取消", role: .cancel) {}
                            } message: {
                                Text("\(rule.displayName.isEmpty ? rule.keyword : rule.displayName)\n已记的账不受影响。")
                            }
                    }
                }
            }
            .navigationTitle(rule == nil ? "新建关键词规则" : "编辑规则")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save)
                        .fontWeight(.semibold)
                        .disabled(keyword.trimmingCharacters(in: .whitespaces).isEmpty || categoryID == nil)
                }
            }
            .onAppear(perform: load)
            .onChange(of: kind) { _, k in
                if !categories.contains(where: { $0.id == categoryID && $0.kind == k }) {
                    categoryID = categories.first(where: { $0.kind == k })?.id
                }
            }
        }
    }

    private func load() {
        guard !didLoad else { return }
        didLoad = true
        if let rule {
            keyword = rule.displayName.isEmpty ? rule.keyword : rule.displayName
            kind = rule.kind ?? DataStore.category(idString: rule.categoryID, in: context)?.kind ?? .expense
            categoryID = UUID(uuidString: rule.categoryID)
            accountID = UUID(uuidString: rule.accountID)
            isEnabled = rule.isEnabled
        } else {
            categoryID = categories.first(where: { $0.kind == .expense })?.id
        }
    }

    private func save() {
        let text = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = rule ?? {
            let r = CategoryRule(keyword: "", displayName: "", isLearned: false, kind: kind, categoryID: nil, accountID: nil)
            context.insert(r)
            return r
        }()
        target.displayName = text
        target.keyword = target.isLearned ? MerchantNormalizer.normalize(text) : text.lowercased()
        target.kind = kind
        target.categoryID = categoryID?.uuidString ?? ""
        target.accountID = accountID?.uuidString ?? ""
        target.isEnabled = isEnabled
        target.updatedAt = Date()
        try? context.save()
        dismiss()
    }
}
