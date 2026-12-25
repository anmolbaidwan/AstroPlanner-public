import PhotosUI
import SwiftUI
import UIKit

// MARK: - Session Log Editor Sheet (Add / Edit)

struct SessionLogEditorSheet: View {
    let existingSession: ImagingSession?
    let activeRig: RigProfile
    let nightVision: Bool
    let onSave: (ImagingSession, UIImage?, Bool) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var targetName: String
    @State private var targetCatalogID: String?
    @State private var showTargetSuggestions = false
    @State private var suggestions: [TargetSuggestion] = []
    @State private var suggestionSearchTask: Task<Void, Never>?

    @State private var date: Date
    @State private var startTime: Date
    @State private var endTime: Date

    @State private var useSubExposureCalculator: Bool
    @State private var integrationHours: Int
    @State private var integrationMinutes: Int
    @State private var frameCountText: String
    @State private var exposureSecondsText: String

    @State private var selectedFilter: String
    @State private var customFilterText: String = ""
    @State private var rigName: String
    @State private var mountMode: String
    @State private var bortleClass: Int
    @State private var includeSeeing: Bool
    @State private var seeingIndex: Int
    @State private var notes: String

    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var attachedImage: UIImage?
    @State private var didRemoveExistingPhoto = false
    @State private var photoLoadTask: Task<Void, Never>?

    private struct TargetSuggestion: Identifiable, Sendable {
        let id: String
        let displayName: String
        let catalogID: String
        let subtitle: String
    }

    init(
        existingSession: ImagingSession?,
        activeRig: RigProfile,
        activeLocation: ObservingLocation,
        defaultSeeingIndex: Int?,
        existingPhoto: UIImage? = nil,
        prefillTarget: CelestialTarget? = nil,
        prefillFilter: String? = nil,
        nightVision: Bool,
        onSave: @escaping (ImagingSession, UIImage?, Bool) -> Void
    ) {
        self.existingSession = existingSession
        self.activeRig = activeRig
        self.nightVision = nightVision
        self.onSave = onSave

        let now = Date()
        let s = existingSession

        let initialTargetName: String = {
            if let existing = s?.targetName, !existing.isEmpty { return existing }
            if let prefillTarget {
                return prefillTarget.name.isEmpty
                    ? prefillTarget.catalogID
                    : "\(prefillTarget.catalogID) \(prefillTarget.name)"
            }
            return ""
        }()
        let initialCatalogID: String? = s?.targetCatalogID ?? prefillTarget?.catalogID

        self._targetName = State(initialValue: initialTargetName)
        self._targetCatalogID = State(initialValue: initialCatalogID)
        self._date = State(initialValue: s?.date ?? now)
        self._startTime = State(initialValue: s?.startTime ?? now.addingTimeInterval(-2 * 3600))
        self._endTime = State(initialValue: s?.endTime ?? now)

        let hasSubs = (s?.frameCount ?? 0) > 0 && (s?.exposureSeconds ?? 0) > 0
        self._useSubExposureCalculator = State(initialValue: hasSubs)
        let mins = (s?.totalIntegrationMinutes ?? 60).safeRoundedInt()
        self._integrationHours = State(initialValue: mins / 60)
        self._integrationMinutes = State(initialValue: mins % 60)
        self._frameCountText = State(initialValue: s?.frameCount.map(String.init) ?? "120")
        self._exposureSecondsText = State(initialValue: s?.exposureSeconds.map { String($0.safeRoundedInt()) } ?? "30")

        let defaultFilter = s?.filterUsed ?? prefillFilter ?? activeRig.builtInFilters.first ?? "Unfiltered"
        self._selectedFilter = State(initialValue: defaultFilter)
        self._rigName = State(initialValue: s?.rigName ?? activeRig.name)
        self._mountMode = State(initialValue: s?.mountMode ?? activeRig.mountMode.rawValue)
        self._bortleClass = State(initialValue: s?.bortleClass ?? activeLocation.bortleClass)
        let resolvedSeeing = s?.seeingIndex ?? defaultSeeingIndex
        self._includeSeeing = State(initialValue: resolvedSeeing != nil)
        self._seeingIndex = State(initialValue: max(1, min(5, resolvedSeeing ?? 3)))
        self._notes = State(initialValue: s?.notes ?? "")
        self._attachedImage = State(initialValue: existingPhoto)
    }

    /// Compact live progress readout for the currently entered/selected target (O(1) lookup).
    private var liveTargetProgressHint: (loggedText: String, goalText: String, percent: Int, isGoalMet: Bool)? {
        let trimmed = targetName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || (targetCatalogID?.isEmpty == false) else { return nil }

        let store = SessionLogStore.shared
        let canonical = store.resolveCanonicalID(catalogID: targetCatalogID, name: trimmed)
        guard !canonical.isEmpty else { return nil }

        let summary = store.progressSummary(forCanonicalID: canonical)
        let customGoal = store.customGoalMinutes(forCanonicalID: canonical)
        let catalogTarget = TargetCatalogStore.shared.target(forCanonicalID: canonical)

        guard summary != nil || customGoal != nil || catalogTarget != nil else { return nil }

        let recommendedMinutes: Int = {
            if let catalogTarget {
                return IntegrationRecommender.recommend(
                    for: catalogTarget,
                    bortleClass: bortleClass,
                    rig: activeRig
                ).recommendedMinutes
            }
            return 120
        }()
        let goalMinutes = customGoal ?? recommendedMinutes
        let loggedMinutes = summary?.totalLoggedMinutes ?? 0
        let pct = goalMinutes > 0 ? ((loggedMinutes / Double(goalMinutes)) * 100.0).safeRoundedInt() : 0
        let isMet = goalMinutes > 0 && loggedMinutes >= Double(goalMinutes) - 0.5
        return (
            IntegrationRecommender.formatProgressDuration(minutes: loggedMinutes),
            IntegrationRecommender.formatProgressDuration(minutes: Double(goalMinutes)),
            pct,
            isMet
        )
    }

    private var computedTotalMinutes: Double {
        if useSubExposureCalculator {
            let frames = Int(frameCountText.trimmingCharacters(in: .whitespaces)) ?? 0
            let exp = Double(exposureSecondsText.trimmingCharacters(in: .whitespaces)) ?? 0
            return ImagingSession.computeIntegrationMinutes(frameCount: frames, exposureSeconds: exp)
        }
        return Double(integrationHours * 60 + integrationMinutes)
    }

    private var filterPresets: [String] {
        var list = activeRig.builtInFilters
        for fallback in ["Dual-Band Ha/OIII", "UV/IR-Cut", "Broadband / None"] where !list.contains(fallback) {
            list.append(fallback)
        }
        return list
    }

    /// Runs a 200ms debounced off-main catalog search across OpenNGC targets and named HYG stars.
    private func scheduleSuggestionSearch(for rawQuery: String) {
        suggestionSearchTask?.cancel()
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else {
            showTargetSuggestions = false
            suggestions = []
            return
        }

        showTargetSuggestions = true
        suggestionSearchTask = Task {
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }

            let results = await Task.detached(priority: .userInitiated) { () -> [TargetSuggestion] in
                async let dsoTask = TargetCatalogLoader.shared.search(trimmed, limit: 10)
                async let starTask = SkyCatalogLoader.shared.searchStars(trimmed, limit: 5)
                let (dsoHits, starHits) = await (dsoTask, starTask)

                var built: [TargetSuggestion] = []
                built.reserveCapacity(dsoHits.count + starHits.count)
                for target in dsoHits {
                    built.append(
                        TargetSuggestion(
                            id: "dso-\(target.id)",
                            displayName: target.name.isEmpty ? target.catalogID : target.name,
                            catalogID: target.catalogID,
                            subtitle: "\(target.catalogID) · \(target.category.rawValue) · \(target.constellation)"
                        )
                    )
                }
                for star in starHits {
                    built.append(
                        TargetSuggestion(
                            id: "star-\(star.id)",
                            displayName: star.name,
                            catalogID: star.hip.map { "HIP \($0)" } ?? star.constellation,
                            subtitle: String(format: "Star · mag %.1f · %@", star.magnitude, star.constellation)
                        )
                    )
                }
                return built
            }.value

            guard !Task.isCancelled else { return }
            suggestions = results
        }
    }

    var body: some View {
        let nv = nightVision

        NavigationStack {
            ZStack {
                AstroCanvasBackground(nightVision: nv)

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        // 1. Target Picker (12,588 OpenNGC + HYG Named Stars + Free-text)
                        sectionCard(title: "TARGET", nightVision: nv) {
                            VStack(alignment: .leading, spacing: 8) {
                                TextField("Search M31, NGC 7000, Vega, or enter custom…", text: $targetName)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                                    .padding(10)
                                    .background(AstroTheme.subtleSurface(nightVision: nv), in: RoundedRectangle(cornerRadius: 10))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10)
                                            .stroke(AstroTheme.hairline(nightVision: nv), lineWidth: 0.7)
                                    )
                                    .onChange(of: targetName) { _, newValue in
                                        scheduleSuggestionSearch(for: newValue)
                                    }

                                if let catID = targetCatalogID, !catID.isEmpty {
                                    HStack(spacing: 6) {
                                        Text("CATALOG ID: \(catID)")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(AstroTheme.accent(nightVision: nv))
                                        Spacer()
                                        Button("Clear ID") {
                                            targetCatalogID = nil
                                        }
                                        .font(.caption2)
                                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                                    }
                                }

                                if let hint = liveTargetProgressHint {
                                    HStack(spacing: 5) {
                                        Image(systemName: hint.isGoalMet ? "checkmark.circle.fill" : "chart.bar.fill")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(
                                                hint.isGoalMet
                                                    ? (nv ? AstroTheme.redPrimary : AstroTheme.tierColor(.excellent, nightVision: false))
                                                    : AstroTheme.accent(nightVision: nv)
                                            )
                                        Text("Progress: \(hint.loggedText) / \(hint.goalText) · \(hint.percent)%")
                                            .font(.caption2.weight(.semibold))
                                            .monospacedDigit()
                                            .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                                        Spacer()
                                    }
                                }

                                if showTargetSuggestions && !suggestions.isEmpty {
                                    VStack(spacing: 0) {
                                        ForEach(Array(suggestions.prefix(6).enumerated()), id: \.element.id) { idx, hit in
                                            Button {
                                                targetName = hit.displayName == hit.catalogID
                                                    ? hit.catalogID
                                                    : "\(hit.catalogID) \(hit.displayName)"
                                                targetCatalogID = hit.catalogID
                                                showTargetSuggestions = false
                                            } label: {
                                                HStack {
                                                    VStack(alignment: .leading, spacing: 2) {
                                                        Text(hit.displayName)
                                                            .font(.caption.weight(.semibold))
                                                            .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                                                        Text(hit.subtitle)
                                                            .font(.caption2)
                                                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                                                    }
                                                    Spacer()
                                                    Image(systemName: "arrow.up.left")
                                                        .font(.caption2)
                                                        .foregroundStyle(AstroTheme.accent(nightVision: nv))
                                                }
                                                .padding(.vertical, 8)
                                                .padding(.horizontal, 10)
                                                .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)

                                            if idx < min(6, suggestions.count) - 1 {
                                                InstrumentDivider(nightVision: nv)
                                            }
                                        }
                                    }
                                    .background(AstroTheme.subtleSurface(nightVision: nv), in: RoundedRectangle(cornerRadius: 10))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10)
                                            .stroke(AstroTheme.hairline(nightVision: nv), lineWidth: 0.6)
                                    )
                                }
                            }
                        }

                        // 2. Date & 12-hour AM/PM Session Times
                        sectionCard(title: "DATE & TIME (12-HOUR)", nightVision: nv) {
                            VStack(spacing: 10) {
                                DatePicker("Session Date", selection: $date, displayedComponents: .date)
                                    .font(.subheadline)
                                    .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                                    .tint(AstroTheme.accent(nightVision: nv))

                                InstrumentDivider(nightVision: nv)

                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Start (\(AstroTimeFormat.time(startTime)))")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                                        DatePicker("", selection: $startTime, displayedComponents: .hourAndMinute)
                                            .labelsHidden()
                                            .tint(AstroTheme.accent(nightVision: nv))
                                    }
                                    Spacer()
                                    VStack(alignment: .trailing, spacing: 2) {
                                        Text("End (\(AstroTimeFormat.time(endTime)))")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                                        DatePicker("", selection: $endTime, displayedComponents: .hourAndMinute)
                                            .labelsHidden()
                                            .tint(AstroTheme.accent(nightVision: nv))
                                    }
                                }
                            }
                        }

                        // 3. Total Integration Time & Sub-Exposure Calculator
                        sectionCard(title: "INTEGRATION TIME", nightVision: nv) {
                            VStack(alignment: .leading, spacing: 12) {
                                Picker("Entry Mode", selection: $useSubExposureCalculator) {
                                    Text("Direct Total").tag(false)
                                    Text("Sub-Exposure Calc").tag(true)
                                }
                                .pickerStyle(.segmented)
                                .id("int-mode-\(nv)")

                                if useSubExposureCalculator {
                                    HStack(spacing: 12) {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text("FRAMES")
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                                            TextField("120", text: $frameCountText)
                                                .keyboardType(.numberPad)
                                                .font(.subheadline.weight(.semibold))
                                                .monospacedDigit()
                                                .padding(8)
                                                .background(AstroTheme.subtleSurface(nightVision: nv), in: RoundedRectangle(cornerRadius: 8))
                                        }

                                        Text("×")
                                            .font(.title3.weight(.semibold))
                                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                                            .padding(.top, 14)

                                        VStack(alignment: .leading, spacing: 4) {
                                            Text("EXPOSURE (SEC)")
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                                            TextField("30", text: $exposureSecondsText)
                                                .keyboardType(.decimalPad)
                                                .font(.subheadline.weight(.semibold))
                                                .monospacedDigit()
                                                .padding(8)
                                                .background(AstroTheme.subtleSurface(nightVision: nv), in: RoundedRectangle(cornerRadius: 8))
                                        }
                                    }
                                } else {
                                    HStack(spacing: 16) {
                                        Stepper(value: $integrationHours, in: 0...48) {
                                            Text("\(integrationHours) hr")
                                                .font(.subheadline.weight(.semibold))
                                                .monospacedDigit()
                                        }
                                        Stepper(value: $integrationMinutes, in: 0...55, step: 5) {
                                            Text("\(integrationMinutes) min")
                                                .font(.subheadline.weight(.semibold))
                                                .monospacedDigit()
                                        }
                                    }
                                    .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                                    .tint(AstroTheme.accent(nightVision: nv))
                                }

                                // Live computed total pill
                                let previewMins = max(1, computedTotalMinutes.safeRoundedInt())
                                HStack {
                                    Text("TOTAL INTEGRATION")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                                    Spacer()
                                    Text("\(previewMins / 60)h \(previewMins % 60)m (\(previewMins) min)")
                                        .font(.caption.weight(.bold))
                                        .monospacedDigit()
                                        .foregroundStyle(AstroTheme.accent(nightVision: nv))
                                }
                            }
                        }

                        // 4. Filter, Rig, Bortle & Seeing
                        sectionCard(title: "FILTER & CONDITIONS", nightVision: nv) {
                            VStack(alignment: .leading, spacing: 12) {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        ForEach(filterPresets, id: \.self) { preset in
                                            let isPicked = selectedFilter == preset && customFilterText.isEmpty
                                            Button {
                                                selectedFilter = preset
                                                customFilterText = ""
                                            } label: {
                                                Text(preset)
                                                    .font(.caption2.weight(.semibold))
                                                    .foregroundStyle(
                                                        isPicked
                                                            ? AstroTheme.primaryText(nightVision: nv)
                                                            : AstroTheme.secondaryText(nightVision: nv)
                                                    )
                                                    .padding(.horizontal, 10)
                                                    .padding(.vertical, 6)
                                                    .background(
                                                        isPicked
                                                            ? (nv ? AstroTheme.redBorder : AstroTheme.graphiteElevated)
                                                            : AstroTheme.subtleSurface(nightVision: nv),
                                                        in: Capsule()
                                                    )
                                                    .overlay(
                                                        Capsule().stroke(
                                                            isPicked
                                                                ? (nv ? AstroTheme.redPrimary : Color.white.opacity(0.24))
                                                                : AstroTheme.hairline(nightVision: nv),
                                                            lineWidth: 0.5
                                                        )
                                                    )
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }

                                TextField("Or type custom filter (e.g., Optolong L-eXtreme)", text: $customFilterText)
                                    .font(.caption)
                                    .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                                    .padding(8)
                                    .background(AstroTheme.subtleSurface(nightVision: nv), in: RoundedRectangle(cornerRadius: 8))

                                InstrumentDivider(nightVision: nv)

                                HStack {
                                    Text("Rig")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                                    Spacer()
                                    TextField("Rig name", text: $rigName)
                                        .multilineTextAlignment(.trailing)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                                }

                                Picker("Mount Mode", selection: $mountMode) {
                                    ForEach(MountMode.allCases) { mode in
                                        Text(mode.rawValue).tag(mode.rawValue)
                                    }
                                }
                                .pickerStyle(.segmented)
                                .id("sess-mount-\(nv)")

                                Stepper(value: $bortleClass, in: 1...9) {
                                    Text("Site Sky Quality: Bortle \(bortleClass)")
                                        .font(.caption.weight(.semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                                }
                                .tint(AstroTheme.accent(nightVision: nv))

                                Toggle(isOn: $includeSeeing) {
                                    Text("Record Seeing Index (1–5)")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                                }
                                .tint(AstroTheme.accent(nightVision: nv))

                                if includeSeeing {
                                    Stepper(value: $seeingIndex, in: 1...5) {
                                        Text("Seeing: \(seeingIndex) / 5")
                                            .font(.caption.weight(.semibold))
                                            .monospacedDigit()
                                            .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                                    }
                                    .tint(AstroTheme.accent(nightVision: nv))
                                }
                            }
                        }

                        // 5. Final Image Attachment (PhotosPicker)
                        sectionCard(title: "FINAL IMAGE ATTACHMENT", nightVision: nv) {
                            VStack(alignment: .leading, spacing: 10) {
                                if let image = attachedImage {
                                    Image(uiImage: image)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(maxWidth: .infinity, maxHeight: 200)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .stroke(AstroTheme.hairline(nightVision: nv), lineWidth: 0.7)
                                        )
                                }

                                HStack(spacing: 12) {
                                    PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                                        Label(
                                            attachedImage == nil ? "Attach Stacked Photo" : "Replace Photo",
                                            systemImage: "photo.on.rectangle.angled"
                                        )
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(AstroTheme.accent(nightVision: nv))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(AstroTheme.subtleSurface(nightVision: nv), in: Capsule())
                                        .overlay(Capsule().stroke(AstroTheme.hairline(nightVision: nv), lineWidth: 0.7))
                                    }

                                    if attachedImage != nil {
                                        Button("Remove", role: .destructive) {
                                            attachedImage = nil
                                            selectedPhotoItem = nil
                                            didRemoveExistingPhoto = true
                                        }
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(AstroTheme.warningColor(nightVision: nv))
                                    }
                                }
                            }
                        }

                        // 6. Session Notes
                        sectionCard(title: "SESSION NOTES", nightVision: nv) {
                            TextEditor(text: $notes)
                                .frame(minHeight: 80)
                                .font(.caption)
                                .scrollContentBackground(.hidden)
                                .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                                .padding(6)
                                .background(AstroTheme.subtleSurface(nightVision: nv), in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                    .padding(16)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle(existingSession == nil ? "Log Imaging Session" : "Edit Session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saveSession()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(AstroTheme.accent(nightVision: nv))
                    .disabled(targetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .toolbarBackground(AstroTheme.canvas(nightVision: nv), for: .navigationBar)
            .toolbarBackgroundVisibility(.visible, for: .navigationBar)
            .onChange(of: selectedPhotoItem) { _, item in
                photoLoadTask?.cancel()
                photoLoadTask = nil
                guard let item else { return }
                photoLoadTask = Task {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        guard !Task.isCancelled else { return }
                        let image = await Task.detached(priority: .userInitiated) {
                            UIImage(data: data)
                        }.value
                        guard !Task.isCancelled else { return }
                        if let image {
                            attachedImage = image
                            didRemoveExistingPhoto = false
                        }
                    }
                }
            }
            .task(id: existingSession?.photoFilename) {
                guard let session = existingSession,
                      session.photoFilename != nil,
                      attachedImage == nil,
                      !didRemoveExistingPhoto else {
                    return
                }
                if let loaded = await SessionLogStore.shared.loadFullPhotoAsync(for: session),
                   !Task.isCancelled,
                   !didRemoveExistingPhoto {
                    attachedImage = loaded
                }
            }
            .onDisappear {
                suggestionSearchTask?.cancel()
                suggestionSearchTask = nil
                photoLoadTask?.cancel()
                photoLoadTask = nil
            }
        }
    }

    private func sectionCard<Content: View>(
        title: String,
        nightVision nv: Bool,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 10, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
            content()
                .padding(12)
                .instrumentCard(nightVision: nv, cornerRadius: 12)
        }
    }

    private func saveSession() {
        let trimmedTarget = targetName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTarget.isEmpty else { return }

        let finalFilter = customFilterText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? selectedFilter
            : customFilterText.trimmingCharacters(in: .whitespacesAndNewlines)

        let frames = useSubExposureCalculator ? Int(frameCountText.trimmingCharacters(in: .whitespaces)) : nil
        let expSec = useSubExposureCalculator ? Double(exposureSecondsText.trimmingCharacters(in: .whitespaces)) : nil
        let totalMins = max(1.0, computedTotalMinutes)
        let canonicalID = SessionLogStore.shared.resolveCanonicalID(
            catalogID: targetCatalogID,
            name: trimmedTarget
        )

        let session = ImagingSession(
            id: existingSession?.id ?? UUID(),
            targetName: trimmedTarget,
            targetCatalogID: targetCatalogID,
            canonicalTargetID: canonicalID,
            date: date,
            startTime: startTime,
            endTime: endTime,
            totalIntegrationMinutes: totalMins,
            frameCount: frames,
            exposureSeconds: expSec,
            filterUsed: finalFilter,
            rigName: rigName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? activeRig.name : rigName,
            mountMode: mountMode,
            bortleClass: bortleClass,
            seeingIndex: includeSeeing ? seeingIndex : nil,
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
            photoFilename: existingSession?.photoFilename,
            createdAt: existingSession?.createdAt ?? Date()
        )

        onSave(session, attachedImage, didRemoveExistingPhoto)
        dismiss()
    }
}

// MARK: - Session Detail Sheet + Full-Screen Photo Viewer + Share Card Export

struct SessionLogDetailSheet: View {
    let session: ImagingSession
    let initialPhoto: UIImage?
    let nightVision: Bool
    let onEdit: () -> Void
    let onDelete: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var loadedPhoto: UIImage?
    @State private var showFullScreenPhoto = false
    @State private var showShareCard = false

    init(
        session: ImagingSession,
        photo: UIImage? = nil,
        nightVision: Bool,
        onEdit: @escaping () -> Void,
        onDelete: @escaping () -> Void
    ) {
        self.session = session
        self.initialPhoto = photo
        self.nightVision = nightVision
        self.onEdit = onEdit
        self.onDelete = onDelete
        self._loadedPhoto = State(initialValue: photo ?? SessionLogStore.shared.cachedThumbnail(for: session))
    }

    var body: some View {
        let nv = nightVision
        let photo = loadedPhoto

        NavigationStack {
            ZStack {
                AstroCanvasBackground(nightVision: nv)

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if let photo {
                            Button {
                                showFullScreenPhoto = true
                            } label: {
                                ZStack(alignment: .bottomTrailing) {
                                    Image(uiImage: photo)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(maxWidth: .infinity, maxHeight: 280)
                                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                .stroke(AstroTheme.hairline(nightVision: nv), lineWidth: 0.8)
                                        )

                                    Label("Full Screen", systemImage: "arrow.up.left.and.arrow.down.right")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(.black.opacity(0.65), in: Capsule())
                                        .padding(10)
                                }
                            }
                            .buttonStyle(.plain)
                        }

                        // Target Header
                        VStack(alignment: .leading, spacing: 4) {
                            Text(session.targetName)
                                .font(.title2.weight(.bold))
                                .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                            Text("\(AstroTimeFormat.shortDate(session.date)) · \(session.timeWindowFormatted)")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                        }

                        // Export Dark Instagram / Discord Share Card CTA
                        Button {
                            showShareCard = true
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "square.and.arrow.up.on.square")
                                    .font(.subheadline.weight(.semibold))
                                Text("Generate Dark Share Card")
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Text("IG / Discord")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                            }
                            .foregroundStyle(nv ? AstroTheme.redPrimary : AstroTheme.primaryText(nightVision: false))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(
                                nv
                                    ? AstroTheme.canvas(nightVision: true)
                                    : AstroTheme.graphiteElevated.opacity(0.92),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(
                                        nv ? AstroTheme.redPrimary.opacity(0.75) : Color.white.opacity(0.16),
                                        lineWidth: nv ? 0.9 : 0.5
                                    )
                            )
                        }
                        .buttonStyle(.plain)

                        // Telemetry Grid
                        VStack(spacing: 10) {
                            telemetryRow("Integration", value: session.formattedIntegration, nightVision: nv)
                            if let subs = session.subExposureSummary {
                                InstrumentDivider(nightVision: nv)
                                telemetryRow("Sub-Exposures", value: subs, nightVision: nv)
                            }
                            InstrumentDivider(nightVision: nv)
                            telemetryRow("Filter", value: session.filterUsed, nightVision: nv)
                            InstrumentDivider(nightVision: nv)
                            telemetryRow("Rig & Mount", value: "\(session.rigName) · \(session.mountMode)", nightVision: nv)
                            InstrumentDivider(nightVision: nv)
                            telemetryRow("Sky Quality", value: "Bortle \(session.bortleClass)", nightVision: nv)
                            if let seeing = session.seeingIndex {
                                InstrumentDivider(nightVision: nv)
                                let scaleMax = seeing > 5 ? 8 : 5
                                telemetryRow("Seeing Index", value: "\(seeing) / \(scaleMax)", nightVision: nv)
                            }
                        }
                        .padding(14)
                        .instrumentCard(nightVision: nv, cornerRadius: 14)

                        if !session.notes.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("NOTES")
                                    .font(.system(size: 10, weight: .bold))
                                    .tracking(0.8)
                                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                                Text(session.notes)
                                    .font(.subheadline)
                                    .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .instrumentCard(nightVision: nv, cornerRadius: 14)
                        }

                        Button(role: .destructive) {
                            onDelete()
                            dismiss()
                        } label: {
                            Label("Delete Session", systemImage: "trash")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AstroTheme.warningColor(nightVision: nv))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(16)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("Session Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Edit") {
                        dismiss()
                        onEdit()
                    }
                    .foregroundStyle(AstroTheme.accent(nightVision: nv))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(AstroTheme.accent(nightVision: nv))
                }
            }
            .toolbarBackground(AstroTheme.canvas(nightVision: nv), for: .navigationBar)
            .toolbarBackgroundVisibility(.visible, for: .navigationBar)
            .fullScreenCover(isPresented: $showFullScreenPhoto) {
                if let photo {
                    FullScreenSessionPhotoViewer(image: photo, title: session.targetName)
                }
            }
            .sheet(isPresented: $showShareCard) {
                SessionShareCardSheet(session: session, photo: photo, nightVision: nv)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
            .task(id: session.photoFilename) {
                guard initialPhoto == nil, session.photoFilename != nil else { return }
                if let fullImage = await SessionLogStore.shared.loadFullPhotoAsync(for: session),
                   !Task.isCancelled {
                    loadedPhoto = fullImage
                }
            }
        }
    }

    private func telemetryRow(_ label: String, value: String, nightVision nv: Bool) -> some View {
        HStack {
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
            Spacer()
            Text(value)
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                .multilineTextAlignment(.trailing)
        }
    }
}

// MARK: - Full-Screen Zoomable Photo Viewer

private struct FullScreenSessionPhotoViewer: View {
    let image: UIImage
    let title: String

    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1.0

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()

            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .scaleEffect(scale)
                .gesture(
                    MagnificationGesture()
                        .onChanged { value in
                            scale = max(1.0, min(5.0, value))
                        }
                        .onEnded { _ in
                            if scale < 1.1 {
                                withAnimation(.snappy) { scale = 1.0 }
                            }
                        }
                )
                .onTapGesture(count: 2) {
                    withAnimation(.snappy) {
                        scale = scale > 1.5 ? 1.0 : 2.5
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
        }
    }
}

// MARK: - Dark Instagram / Discord Share Card Sheet & ImageRenderer

struct SessionShareCardSheet: View {
    let session: ImagingSession
    let photo: UIImage?
    let nightVision: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var renderedImage: UIImage?

    var body: some View {
        let nv = nightVision

        NavigationStack {
            ZStack {
                AstroCanvasBackground(nightVision: nv)

                ScrollView {
                    VStack(spacing: 18) {
                        // Live Preview of the Dark Share Card
                        SessionShareCardView(session: session, photo: photo)
                            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 20, style: .continuous)
                                    .stroke(Color.white.opacity(0.14), lineWidth: 1)
                            )
                            .shadow(color: .black.opacity(0.45), radius: 18, y: 10)

                        if let renderedImage {
                            let sharePreview = Image(uiImage: renderedImage)
                            ShareLink(
                                item: sharePreview,
                                preview: SharePreview(
                                    "\(session.targetName) · \(session.formattedIntegration)",
                                    image: sharePreview
                                )
                            ) {
                                HStack(spacing: 8) {
                                    Image(systemName: "square.and.arrow.up")
                                        .font(.subheadline.weight(.bold))
                                    Text("Share to Instagram, Discord & Photos")
                                        .font(.subheadline.weight(.bold))
                                }
                                .foregroundStyle(nv ? Color.black : AstroTheme.obsidianBase)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(
                                    nv ? AstroTheme.redPrimary : AstroTheme.coolOffWhite,
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                )
                            }
                        } else {
                            ProgressView("Rendering Share Card…")
                                .tint(AstroTheme.accent(nightVision: nv))
                        }
                    }
                    .padding(18)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("Share Card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(AstroTheme.accent(nightVision: nv))
                }
            }
            .toolbarBackground(AstroTheme.canvas(nightVision: nv), for: .navigationBar)
            .toolbarBackgroundVisibility(.visible, for: .navigationBar)
            .task {
                renderShareCardImage()
            }
        }
    }

    @MainActor
    private func renderShareCardImage() {
        let cardView = SessionShareCardView(session: session, photo: photo)
            .frame(width: 420)
        let renderer = ImageRenderer(content: cardView)
        renderer.scale = 3.0
        renderedImage = renderer.uiImage
    }
}

/// Dark Aurora-themed Instagram / Discord-ready card stamped with astrophoto & session metadata.
struct SessionShareCardView: View {
    let session: ImagingSession
    let photo: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Photo hero or deep twilight nebula gradient
            ZStack(alignment: .bottomLeading) {
                if let photo {
                    Image(uiImage: photo)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity)
                        .frame(height: 310)
                        .clipped()
                } else {
                    LinearGradient(
                        colors: [
                            AstroTheme.obsidianBase,
                            AstroTheme.vignetteSlateIndigo,
                            AstroTheme.vignetteCoolTeal
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .frame(height: 240)
                    .overlay {
                        Image(systemName: "sparkles")
                            .font(.system(size: 56, weight: .ultraLight))
                            .foregroundStyle(AstroTheme.instrumentCyan.opacity(0.45))
                    }
                }

                // Bottom vignette gradient into dark metadata tray
                LinearGradient(
                    colors: [.clear, AstroTheme.obsidianBase],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 90)

                VStack(alignment: .leading, spacing: 3) {
                    if let catID = session.targetCatalogID, !catID.isEmpty,
                       !session.targetName.localizedCaseInsensitiveContains(catID) {
                        Text(catID.uppercased())
                            .font(.system(size: 10, weight: .bold))
                            .tracking(1.1)
                            .foregroundStyle(AstroTheme.instrumentCyan)
                    }
                    Text(session.targetName)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(AstroTheme.coolOffWhite)
                        .shadow(color: .black.opacity(0.7), radius: 6, y: 2)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 12)
            }

            // Metadata Strip
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    statPill(label: "INTEGRATION", value: session.formattedIntegration, highlight: true)
                    statPill(label: "FILTER", value: session.filterUsed, highlight: false)
                    statPill(label: "SKY", value: "Bortle \(session.bortleClass)", highlight: false)
                }

                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(session.rigName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AstroTheme.coolOffWhite)
                        Text(
                            [
                                session.subExposureSummary,
                                session.mountMode,
                                AstroTimeFormat.shortDate(session.date)
                            ]
                            .compactMap { $0 }
                            .joined(separator: "  ·  ")
                        )
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(AstroTheme.mutedSlate)
                    }

                    Spacer()

                    HStack(spacing: 4) {
                        Image(systemName: "sparkles")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(AstroTheme.instrumentCyan)
                        Text("AstroPlanner")
                            .font(.caption2.weight(.bold))
                            .tracking(0.4)
                            .foregroundStyle(AstroTheme.mutedSlate)
                    }
                }
            }
            .padding(18)
            .background(AstroTheme.obsidianBase)
        }
    }

    private func statPill(label: String, value: String, highlight: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 8.5, weight: .bold))
                .tracking(0.7)
                .foregroundStyle(AstroTheme.subtleSteel)
            Text(value)
                .font(.caption.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(highlight ? AstroTheme.instrumentCyan : AstroTheme.coolOffWhite)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            AstroTheme.graphiteGlass.opacity(highlight ? 0.92 : 0.72),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(
                    Color.white.opacity(highlight ? 0.16 : 0.09),
                    lineWidth: 0.5
                )
        )
    }
}
