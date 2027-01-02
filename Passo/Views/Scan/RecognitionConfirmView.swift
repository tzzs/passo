import SwiftUI
import SwiftData
import PassKit

// MARK: - Recognition Confirm View

/// Step 2: User confirms/edits OCR-extracted fields before generating a Wallet pass.
/// Design reference: HiFiConfirm in hifi-screens.jsx
struct RecognitionConfirmView: View {
    @Environment(\.dismiss)      private var dismiss
    @ObservedObject private var achievements = AchievementService.shared
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme)  private var colorScheme

    @Bindable var ticket: Ticket

    /// `.confirm` = import / manual-create flow (wallet + save-only, gated).
    /// `.edit` = editing an already-saved ticket (single 保存 button, no gates).
    enum Mode { case confirm, edit }
    var mode: Mode = .confirm
    var originalTicket: Ticket?
    var importEvidence: LocalTicketEvidence?
    /// Called only after a successful save or explicit discard of a shared item.
    var onShareResolved: (() -> Void)?
    var shareNeedsManualInput = false
    @State private var showDiscardShare = false
    @State private var didPersistTicket = false
    @State private var initialTiming: Timing?
    @State private var hasTriedIntelligence = false
    @State private var isRefining = false
    @State private var refinementChangedFields = false
    @State private var refinementTask: Task<TicketFieldSuggestion?, Never>?

    @AppStorage("signingNodePreference") private var nodeRaw = NodePreference.auto.rawValue
    @AppStorage("isPro") private var isPro = false

    @Query private var allTickets: [Ticket]

    @State private var showAddedToast = false
    @State private var isSigning = false
    @State private var signingError: String?
    @State private var pkpassData: Data?
    @State private var showWalletSheet = false
    @State private var showAddFieldSheet = false
    @State private var newFieldLabel = ""
    @State private var newFieldValue = ""
    @State private var showProGate = false
    @State private var showDuplicateAlert = false
    @State private var pendingAfterDuplicate: PendingAction?
    @State private var saveError: String?

    /// Which import path to resume after the user acknowledges a duplicate.
    private enum PendingAction { case wallet, saveOnly }
    private struct Timing {
        let date: Date?
        let type: TicketType
        let expiry: Date?
    }

    private var nodePreference: NodePreference { NodePreference(rawValue: nodeRaw) ?? .auto }

    private var isDark: Bool { colorScheme == .dark }
    private var theme: TicketTheme { ticket.ticketType.theme }

    var body: some View {
        Group {
            if mode == .confirm, importEvidence != nil, LocalTicketIntelligence.isAvailable {
                editorContent
                    .disabled(isRefining)
                    .overlay { refinementOverlay }
                    .task { await refineImportIfPossible() }
                    .onDisappear { skipRefinement() }
            } else {
                // Keep the normal editor hierarchy identical on unsupported
                // devices and in manual / edit flows. No inference UI attached.
                editorContent
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            if initialTiming == nil {
                initialTiming = Timing(date: ticket.eventDate, type: ticket.ticketType, expiry: ticket.expiresAt)
            }
        }
        .sheet(isPresented: $showAddFieldSheet) {
            addFieldSheet
        }
        .sheet(isPresented: $showWalletSheet) {
            if let data = pkpassData {
                WalletPresenter(passData: data) {
                    onPassAdded()
                } onCancelled: {
                    showWalletSheet = false
                }
                .ignoresSafeArea()
            }
        }
        .alert("签名失败", isPresented: .constant(signingError != nil), actions: {
            Button("仅保存到票夹") { signingError = nil; performSaveOnly() }
            Button("重试") { signingError = nil; Task { await addToWallet() } }
            Button("取消", role: .cancel) { signingError = nil }
        }, message: {
            Text((signingError ?? "") + "\n\n可以先仅保存到票夹，稍后在详情页重新生成 Wallet 票券。")
        })
        .alert("保存失败", isPresented: .constant(saveError != nil), actions: {
            Button("确定") { saveError = nil }
        }, message: {
            Text(saveError ?? "")
        })
        .alert("可能重复导入", isPresented: $showDuplicateAlert, actions: {
            Button("仍然保存") {
                // pendingAfterDuplicate is already set to the originating path;
                // re-invoke it — the gate now passes since the flag is non-nil.
                switch pendingAfterDuplicate {
                case .wallet:   Task { await addToWallet() }
                case .saveOnly: saveTicketOnly()
                case .none:     break
                }
            }
            Button("取消", role: .cancel) { pendingAfterDuplicate = nil }
        }, message: {
            Text("票夹里已有一张条码、日期、场馆都相同的票据。")
        })
        .alert("丢弃这次导入？", isPresented: $showDiscardShare) {
            Button("丢弃", role: .destructive) {
                onShareResolved?()
                dismiss()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("待确认的共享内容将被移除。")
        }
        .sheet(isPresented: $showProGate) {
            ProUpgradeSheet()
                .environmentObject(StoreService.shared)
        }
    }

    private var editorContent: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                background.ignoresSafeArea()

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        Color.clear
                            .frame(height: AppSpacing.xl + AppSpacing.lg)
                        navigationBar(topInset: proxy.safeAreaInsets.top)
                        if shareNeedsManualInput && !refinementChangedFields { manualRecognitionNotice }
                        if refinementChangedFields {
                            Label("本机智能识别已补充建议，请核对后保存。", systemImage: "sparkles")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .padding(AppSpacing.md)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityIdentifier("localIntelligenceSuggestions")
                        }
                        ticketPreview
                            .padding(.top, AppSpacing.md)
                        editableFieldsCard
                            .padding(.top, AppSpacing.md)
                    }
                    .padding(.bottom, bottomControlReserve(bottomInset: proxy.safeAreaInsets.bottom))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

                if showAddedToast { successToast }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea(.container, edges: .all)
            .overlay(alignment: .bottom) {
                addToWalletButton(bottomInset: proxy.safeAreaInsets.bottom)
            }
        }
        .ignoresSafeArea(.container, edges: .all)
    }

    @ViewBuilder
    private var refinementOverlay: some View {
        if isRefining {
            VStack(spacing: AppSpacing.md) {
                ProgressView()
                Text("正在本机智能识别…").font(.headline)
                Text("图片与文字不会发送到外部 AI 服务。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("使用基础识别结果") { skipRefinement() }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("skipLocalIntelligence")
            }
            .padding(AppSpacing.lg)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: AppSpacing.radiusCard))
            .padding(AppSpacing.lg)
            .accessibilityIdentifier("localIntelligenceProgress")
        }
    }

    private func refineImportIfPossible() async {
        guard mode == .confirm, !hasTriedIntelligence,
              let evidence = importEvidence, LocalTicketIntelligence.canAnalyze(evidence) else { return }
        hasTriedIntelligence = true
        isRefining = true
        let worker = Task { await LocalTicketIntelligence.suggestion(for: evidence) }
        refinementTask = worker
        let result = await worker.value
        guard !Task.isCancelled, isRefining else { return }
        if let result {
            let originalType = ticket.ticketType
            let originalDate = ticket.eventDate
            refinementChangedFields = LocalTicketIntelligence.apply(result, to: ticket, evidence: evidence, allowImageOnlySuggestions: true)
            ticket.reconcileRecognitionExpiry(previousType: originalType, previousDate: originalDate)
            initialTiming = Timing(date: ticket.eventDate, type: ticket.ticketType, expiry: ticket.expiresAt)
        }
        refinementTask = nil
        isRefining = false
    }

    private func skipRefinement() {
        refinementTask?.cancel()
        refinementTask = nil
        isRefining = false
    }

    // MARK: Background

    private var background: some View {
        Group {
            if isDark {
                ZStack {
                    LinearGradient(
                        colors: [theme.backgroundStart, theme.backgroundEnd, Color.black],
                        startPoint: .topLeading,
                        endPoint: UnitPoint(x: 0.5, y: 0.5)
                    )
                    Color.black.opacity(0.5)
                        .offset(y: UIScreen.main.bounds.height * 0.3)
                }
            } else {
                Color(hex: "#F4F1EA")
            }
        }
        .animation(AppAnimation.themeChange, value: ticket.ticketType.rawValue)
    }

    // MARK: Navigation Bar

    private func navigationBar(topInset: CGFloat) -> some View {
        let boundedTopInset = min(topInset, AppSpacing.xl * 2)

        return HStack {
            GlassPillButton(isDark: isDark, action: { dismiss() }) {
                AnyView(
                    Image(systemName: "chevron.left")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(isDark ? .white : .black)
                )
            }
            .accessibilityLabel("返回")
            .accessibilityIdentifier("recognitionBack")
            .disabled(isSigning || didPersistTicket)
            Spacer()
            Text(mode == .edit ? "编辑票据" : "确认信息")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(isDark ? .white : .black)
                .accessibilityIdentifier(mode == .edit ? "editTicketTitle" : "confirmInfoTitle")
            Spacer()
            if onShareResolved != nil {
                GlassPillButton(isDark: isDark, action: { showDiscardShare = true }) {
                    AnyView(Image(systemName: "trash").foregroundStyle(.red))
                }
                .accessibilityLabel("丢弃导入")
                .accessibilityIdentifier("discardShareImport")
                .disabled(isSigning || didPersistTicket)
            } else {
                Color.clear.frame(width: 44)
            }
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.top, boundedTopInset + AppSpacing.sm)
        .padding(.bottom, AppSpacing.sm)
    }

    /// Retain a partially recognized picture so the user can transcribe it
    /// rather than presenting an unrecognized item as a valid parsed ticket.
    private var manualRecognitionNotice: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            Label("未识别到票据信息，请手动填写。", systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("manualRecognitionNotice")
            if let data = ticket.thumbnailData, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 180)
                    .clipShape(RoundedRectangle(cornerRadius: AppSpacing.radiusCard))
                    .accessibilityLabel("原始导入图片")
            }
        }
        .padding(AppSpacing.md)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: AppSpacing.radiusCard))
        .padding(.horizontal, AppSpacing.md)
    }

    // MARK: Ticket Preview (compact)

    private var ticketPreview: some View {
        TicketCardView(ticket: ticket, size: .compact, isDark: isDark)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 20)
            .accessibilityIdentifier("editTicketPreview")
            .animation(AppAnimation.themeChange, value: ticket.ticketType.rawValue)
    }

    // MARK: Editable Fields Card

    private var editableFieldsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Type selector
            typeSelector

            Divider().padding(.horizontal, AppSpacing.md)

            // Field rows
            fieldRow(systemIcon: "textformat",        label: "活动名称",  value: $ticket.title)
            Divider().padding(.horizontal, AppSpacing.md)
            fieldRow(systemIcon: "mappin.and.ellipse", label: "场馆",      value: $ticket.venue)
            Divider().padding(.horizontal, AppSpacing.md)
            dateRow
            Divider().padding(.horizontal, AppSpacing.md)
            fieldRow(systemIcon: "clock",             label: "时间",      value: $ticket.eventTime)
            Divider().padding(.horizontal, AppSpacing.md)
            fieldRow(systemIcon: "chair.lounge",      label: "座位",      value: $ticket.seatInfo)
            Divider().padding(.horizontal, AppSpacing.md)
            fieldRow(systemIcon: "barcode",           label: "条码内容",  value: $ticket.barcodeValue)
            typeSpecificFields

            Divider().padding(.horizontal, AppSpacing.md)
            tagsRow
            Divider().padding(.horizontal, AppSpacing.md)

            // Existing parsed/custom values remain editable. Empty parser
            // default labels do not consume one of the two custom slots.
            if !ticket.extraField1Label.isEmpty {
                fieldRow(systemIcon: "textformat", label: ticket.extraField1Label, value: $ticket.extraField1Value)
                Divider().padding(.horizontal, AppSpacing.md)
            }
            if !ticket.extraField2Label.isEmpty {
                fieldRow(systemIcon: "textformat", label: ticket.extraField2Label, value: $ticket.extraField2Value)
                Divider().padding(.horizontal, AppSpacing.md)
            }
            addFieldRow
        }
        .background(Color(uiColor: isDark ? .secondarySystemBackground : .systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: AppSpacing.radiusCard))
        .shadow(color: .black.opacity(0.06), radius: 12, y: 4)
        .padding(.horizontal, AppSpacing.md)
    }

    @ViewBuilder
    private var typeSpecificFields: some View {
        switch ticket.ticketType {
        case .train:
            Divider().padding(.horizontal, AppSpacing.md)
            fieldRow(systemIcon: "train.side.front.car", label: "出发站", value: $ticket.routeOrigin)
            fieldRow(systemIcon: "mappin.and.ellipse", label: "到达站", value: $ticket.routeDestination)
            fieldRow(systemIcon: "clock", label: "到达时间", value: $ticket.arrivalTime)
            fieldRow(systemIcon: "clock.arrow.circlepath", label: "行程时长", value: $ticket.routeDuration)
        case .member:
            Divider().padding(.horizontal, AppSpacing.md)
            fieldRow(systemIcon: "star", label: "会员等级", value: $ticket.memberLevel)
            fieldRow(systemIcon: "number", label: "会员积分", value: $ticket.memberPoints)
        case .scenic:
            Divider().padding(.horizontal, AppSpacing.md)
            fieldRow(systemIcon: "clock", label: "入场时段", value: $ticket.admissionWindow)
        case .movie, .concert, .generic:
            EmptyView()
        }
    }

    private var typeSelector: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("票据类型")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(TicketType.allCases, id: \.rawValue) { type in
                        typeChip(type)
                    }
                }
                .padding(.horizontal, 2)
            }
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.vertical, 14)
    }

    private func typeChip(_ type: TicketType) -> some View {
        let isActive = type == ticket.ticketType
        let th = type.theme

        return Button {
            withAnimation(AppAnimation.themeChange) {
                ticket.ticketType = type
            }
        } label: {
            HStack(spacing: 4) {
                Text(type.emoji).font(.system(size: 13))
                Text(type.displayName).font(.system(size: 13, weight: .medium))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(isActive ? th.accent.opacity(0.1) : Color(uiColor: isDark ? .tertiarySystemBackground : .secondarySystemBackground))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(
                        isActive ? th.accent : Color.clear,
                        lineWidth: 1.5
                    )
            )
            .foregroundStyle(isActive ? th.accent : (isDark ? Color.white : Color.black))
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }

    private var dateRow: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            Toggle(isOn: Binding(
                get: { ticket.eventDate != nil },
                set: { ticket.eventDate = $0 ? Date() : nil }
            )) {
                Label("设置日期", systemImage: "calendar")
                    .font(.subheadline)
            }
            .accessibilityIdentifier("recognitionDateToggle")
            if let date = ticket.eventDate {
                DatePicker("日期", selection: Binding(
                    get: { ticket.eventDate ?? date },
                    set: { ticket.eventDate = $0 }
                ), displayedComponents: .date)
                .datePickerStyle(.compact)
                .font(.subheadline)
            }
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.vertical, 10)
    }

    /// Themed SF Symbol tile — rounded square with the ticket's accent tint.
    private func iconTile(_ systemName: String) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(theme.accent.opacity(0.15))
                .frame(width: 32, height: 32)
            Image(systemName: systemName)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(theme.accent)
        }
    }

    private func fieldRow(systemIcon: String, label: String, value: Binding<String>) -> some View {
        HStack(spacing: 12) {
            iconTile(systemIcon)

            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                TextField(LocalizedStringKey(label), text: value)
                    .font(.system(size: 16, weight: .medium))
            }

            Image(systemName: "chevron.right")
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.vertical, 12)
    }

    private var addFieldRow: some View {
        Button {
            newFieldLabel = ""
            newFieldValue = ""
            showAddFieldSheet = true
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Color(uiColor: isDark ? .tertiarySystemBackground : .secondarySystemBackground))
                        .frame(width: 28, height: 28)
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.accent)
                }
                Text("添加自定义字段")
                    .font(.system(size: 15))
                    .foregroundStyle(theme.accent)
                Spacer()
                // Show slot availability
                let usedSlots = ticket.usedExtraFieldCount
                Text("\(usedSlots)/2")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(ticket.usedExtraFieldCount >= 2)
        .padding(.horizontal, AppSpacing.md)
        .padding(.vertical, 12)
    }

    private var addFieldSheet: some View {
        NavigationStack {
            Form {
                Section("字段标签") {
                    TextField("例：取票码、座位区域", text: $newFieldLabel)
                }
                Section("字段内容") {
                    TextField("填写内容", text: $newFieldValue)
                }
            }
            .navigationTitle("添加字段")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showAddFieldSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("添加") {
                        commitCustomField()
                        showAddFieldSheet = false
                    }
                    .disabled(newFieldLabel.isEmpty || newFieldValue.isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: Tags Row

    private var tagsRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                iconTile("tag")
                VStack(alignment: .leading, spacing: 1) {
                    Text("标签")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    if ticket.tags.isEmpty {
                        Text("点击添加标签")
                            .font(.system(size: 15))
                            .foregroundStyle(.tertiary)
                    }
                }
                Spacer()
            }

            if !ticket.tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(ticket.tags, id: \.self) { tag in
                            HStack(spacing: 4) {
                                Text(tag)
                                    .font(.system(size: 13))
                                Button {
                                    ticket.tags = ticket.tags.filter { $0 != tag }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 10, weight: .semibold))
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(theme.accent.opacity(0.1))
                            .foregroundStyle(theme.accent)
                            .clipShape(Capsule())
                            .overlay(Capsule().strokeBorder(theme.accent.opacity(0.3), lineWidth: 1))
                        }

                        if ticket.tags.count < 5 {
                            quickTagPicker
                        }
                    }
                    .padding(.horizontal, 2)
                }
                .padding(.leading, 40)
            } else {
                quickTagPicker
                    .padding(.leading, 40)
            }
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.vertical, 10)
    }

    private var quickTagPicker: some View {
        let suggestions: [String] = {
            switch ticket.ticketType {
            case .movie:   return ["IMAX", "4DX", "情侣座", "VIP"]
            case .concert: return ["内场", "VIP", "看台", "摇滚区"]
            case .train:   return ["商务座", "一等座", "二等座", "卧铺"]
            case .scenic:  return ["成人票", "学生票", "亲子票", "年卡"]
            case .member:  return ["金卡", "银卡", "钻石卡", "年费"]
            case .generic: return ["VIP", "赠票", "电子票", "纸质票"]
            }
        }()

        return Menu {
            ForEach(suggestions.filter { !ticket.tags.contains($0) }, id: \.self) { tag in
                Button(tag) {
                    if !ticket.tags.contains(tag) { ticket.tags.append(tag) }
                }
            }
        } label: {
            Label("添加标签", systemImage: "plus")
                .font(.system(size: 13))
                .foregroundStyle(theme.accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(theme.accent.opacity(0.08))
                .clipShape(Capsule())
                .overlay(Capsule().strokeBorder(theme.accent.opacity(0.2), lineWidth: 1))
        }
    }

    private func commitCustomField() {
        ticket.addExtraField(label: newFieldLabel, value: newFieldValue)
    }

    // MARK: Add to Wallet Button

    @ViewBuilder
    private func addToWalletButton(bottomInset: CGFloat) -> some View {
        if mode == .edit {
            editSaveButton(bottomInset: bottomInset)
        } else {
            confirmButtons(bottomInset: bottomInset)
        }
    }

    private func confirmButtons(bottomInset: CGFloat) -> some View {
        VStack(spacing: 10) {
            Button {
                Task { await addToWallet() }
            } label: {
                HStack(spacing: 8) {
                    if isSigning {
                        ProgressView()
                            .tint(isDark ? Color.black : Color.white)
                    } else {
                        Image(systemName: "wallet.pass.fill")
                            .font(.system(size: 18, weight: .semibold))
                        Text("添加到 Wallet")
                            .font(.system(size: 17, weight: .semibold))
                    }
                }
                .foregroundStyle(isDark ? Color.black : Color.white)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(isDark ? Color.white : Color.black)
                .clipShape(RoundedRectangle(cornerRadius: AppSpacing.radiusButton))
                .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
            }
            .disabled(isSigning || didPersistTicket)

            // Save-only path — useful when signing server is unavailable
            Button {
                saveTicketOnly()
            } label: {
                Text("仅保存到票夹")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            }
            .disabled(isSigning || didPersistTicket)
        }
        .padding(.horizontal, AppSpacing.lg)
        .padding(.top, AppSpacing.sm)
        .padding(.bottom, bottomControlBottomPadding(bottomInset))
    }

    private func editSaveButton(bottomInset: CGFloat) -> some View {
        Button {
            saveEdits()
        } label: {
            Text("保存")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(isDark ? Color.black : Color.white)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(isDark ? Color.white : Color.black)
                .clipShape(RoundedRectangle(cornerRadius: AppSpacing.radiusButton))
                .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
        }
        .padding(.horizontal, AppSpacing.lg)
        .padding(.top, AppSpacing.sm)
        .padding(.bottom, bottomControlBottomPadding(bottomInset))
    }

    private func bottomControlReserve(bottomInset: CGFloat) -> CGFloat {
        switch mode {
        case .edit:
            return 50 + AppSpacing.sm + bottomControlBottomPadding(bottomInset) + AppSpacing.md
        case .confirm:
            return 88 + AppSpacing.sm + bottomControlBottomPadding(bottomInset) + AppSpacing.md
        }
    }

    private func bottomControlBottomPadding(_ safeAreaBottom: CGFloat) -> CGFloat {
        max(safeAreaBottom + AppSpacing.md, AppSpacing.xl)
    }

    // MARK: Success Toast

    private var successToast: some View {
        VStack {
            Spacer()
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text("已添加")
                    .font(.system(size: 15, weight: .medium))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background(.regularMaterial)
            .clipShape(Capsule())
            .shadow(radius: 8, y: 4)
            .padding(.bottom, 60)
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    // MARK: Actions

    private var isAtFreeLimit: Bool {
        StoreService.isAtFreeImportLimit(isPro: isPro, tickets: allTickets, history: achievements.ledger.events)
    }

    /// An already-saved ticket matching this one on barcode + date + venue.
    /// Requires a barcode — without one we can't tell imports apart, so we
    /// never block. nil means "no duplicate, safe to save".
    private var duplicateTicket: Ticket? {
        ticket.duplicate(in: allTickets)
    }

    private func addToWallet() async {
        normalizeEventDate()
        guard !isAtFreeLimit else {
            showProGate = true
            return
        }
        // Stop at a duplicate unless the user already acknowledged it.
        if pendingAfterDuplicate == nil, duplicateTicket != nil {
            pendingAfterDuplicate = .wallet
            showDuplicateAlert = true
            return
        }
        pendingAfterDuplicate = nil

        isSigning = true
        defer { isSigning = false }

        if ticket.passSerialNumber == nil {
            ticket.passSerialNumber = UUID().uuidString
        }

        // Capture a value snapshot to cross the actor boundary safely
        let snapshot = TicketSnapshot(ticket: ticket)
        let pref = nodePreference

        do {
            let data = try await SigningService.sign(snapshot: snapshot, nodePreference: pref)
            pkpassData = data
            showWalletSheet = true
        } catch {
            signingError = (error as? SigningError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func saveTicketOnly() {
        normalizeEventDate()
        guard !isAtFreeLimit else { showProGate = true; return }
        // Stop at a duplicate unless the user already acknowledged it.
        if pendingAfterDuplicate == nil, duplicateTicket != nil {
            pendingAfterDuplicate = .saveOnly
            showDuplicateAlert = true
            return
        }
        pendingAfterDuplicate = nil
        performSaveOnly()
    }

    /// Persist locally + toast + dismiss, with no gate checks. Used by the
    /// save-only button (after gating) and by the signing-failure fallback.
    private func performSaveOnly() {
        normalizeEventDate()
        guard persistTicket(addedToWallet: false) else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation { showAddedToast = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            withAnimation { showAddedToast = false }
            dismiss()
        }
    }

    /// Apply the independent draft only after explicit confirmation.
    private func saveEdits() {
        guard let originalTicket else { return }
        let previous = originalTicket.makeEditDraft()
        normalizeEventDate()
        originalTicket.applyEditableFields(from: ticket)
        originalTicket.expiresAt = ticket.expiresAt
        do {
            try modelContext.save()
            if originalTicket.isCard { AchievementService.shared.record([.cardCreated], ticket: originalTicket) }
        } catch {
            originalTicket.applyEditableFields(from: previous)
            originalTicket.expiresAt = previous.expiresAt
            saveError = "保存失败：\(error.localizedDescription)"
            return
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        dismiss()
    }

    private func normalizeEventDate() {
        let initial = initialTiming ?? Timing(date: ticket.eventDate, type: ticket.ticketType, expiry: ticket.expiresAt)
        let normalized = Ticket.eventTimestamp(day: ticket.eventDate, time: ticket.eventTime)
        let hadDerivedExpiry = initial.date != nil && initial.expiry == Ticket.defaultExpiry(for: initial.type, eventDate: initial.date)
        ticket.eventDate = normalized
        if hadDerivedExpiry || (mode == .confirm && ticket.expiresAt == nil && normalized != nil) {
            ticket.expiresAt = Ticket.defaultExpiry(for: ticket.ticketType, eventDate: normalized)
        }
    }

    private func onPassAdded() {
        // Pass is already in Wallet; surface a local-save failure but don't lose
        // the success feedback for the Wallet add itself.
        guard persistTicket(addedToWallet: true) else {
            showWalletSheet = false
            return
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        showWalletSheet = false
        withAnimation { showAddedToast = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            withAnimation { showAddedToast = false }
            dismiss()
        }
    }

    /// Insert ticket into SwiftData context (if not already inserted) and save.
    /// Returns false (and sets `saveError`) when the save fails, so callers can
    /// avoid showing a misleading success toast.
    @discardableResult
    private func persistTicket(addedToWallet: Bool) -> Bool {
        guard !didPersistTicket else { return false }
        ticket.isAddedToWallet = addedToWallet
        // Insert only if the ticket has no persistent model ID yet
        if ticket.persistentModelID.storeIdentifier == nil {
            modelContext.insert(ticket)
        }
        do {
            try modelContext.save()
            didPersistTicket = true
            onShareResolved?()
            var kinds: [AchievementEvent.Kind] = [.ticketImported]
            if ticket.isCard { kinds.append(.cardCreated) }
            if addedToWallet { kinds.append(.walletAdded) }
            AchievementService.shared.record(kinds, ticket: ticket)
            return true
        } catch {
            // Keep the uncommitted shared payload for retry; do not acknowledge.
            saveError = "保存失败：\(error.localizedDescription)"
            return false
        }
    }
}

/// Keeps one detached draft for the full lifetime of the editor presentation.
struct RecognitionEditSheet: View {
    let original: Ticket
    @State private var draft: Ticket

    init(ticket: Ticket) {
        original = ticket
        _draft = State(initialValue: ticket.makeEditDraft())
    }

    var body: some View {
        RecognitionConfirmView(ticket: draft, mode: .edit, originalTicket: original)
    }
}
