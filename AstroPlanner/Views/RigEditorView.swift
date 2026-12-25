import SwiftUI

struct RigEditorView: View {
    let existingRig: RigProfile?
    let nightVision: Bool
    let onSave: (RigProfile) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var apertureMm = "80"
    @State private var focalLengthMm = "480"
    @State private var sensorWidthMm = "23.5"
    @State private var sensorHeightMm = "15.6"
    @State private var filtersText = "UV/IR-Cut"
    @State private var mountMode: MountMode = .equatorial

    private var computedFOV: String {
        let fl = Double(focalLengthMm) ?? 0
        let sw = Double(sensorWidthMm) ?? 0
        let sh = Double(sensorHeightMm) ?? 0
        guard fl > 0, sw > 0, sh > 0 else { return "—" }
        let w = RigProfile.computeFOVDegrees(sensorDimensionMm: sw, focalLengthMm: fl)
        let h = RigProfile.computeFOVDegrees(sensorDimensionMm: sh, focalLengthMm: fl)
        return String(format: "%.2f° × %.2f°", w, h)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AstroCanvasBackground(nightVision: nightVision)

                Form {
                    Section("Profile") {
                        TextField("Rig Name (e.g. RedCat 51 + ASI2600)", text: $name)
                        Picker("Mount Mode", selection: $mountMode) {
                            ForEach(MountMode.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                    }
                    .listRowBackground(AstroTheme.surface(nightVision: nightVision))

                    Section("Optics & Sensor") {
                        numericRow("Aperture (mm)", text: $apertureMm)
                        numericRow("Focal Length (mm)", text: $focalLengthMm)
                        numericRow("Sensor Width (mm)", text: $sensorWidthMm)
                        numericRow("Sensor Height (mm)", text: $sensorHeightMm)
                        HStack {
                            Text("Computed FOV")
                                .foregroundStyle(AstroTheme.secondaryText(nightVision: nightVision))
                            Spacer()
                            Text(computedFOV)
                                .monospacedDigit()
                                .foregroundStyle(AstroTheme.primaryText(nightVision: nightVision))
                        }
                    }
                    .listRowBackground(AstroTheme.surface(nightVision: nightVision))

                    Section("Filters (comma-separated)") {
                        TextField("UV/IR-Cut, Dual-Band OIII/Ha", text: $filtersText)
                    }
                    .listRowBackground(AstroTheme.surface(nightVision: nightVision))
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle(existingRig == nil ? "New Rig" : "Edit Rig")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") { saveRig() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                if let rig = existingRig {
                    name = rig.name
                    apertureMm = String(format: "%.0f", rig.apertureMm)
                    focalLengthMm = String(format: "%.0f", rig.focalLengthMm)
                    sensorWidthMm = String(format: "%.2f", rig.sensorWidthMm)
                    sensorHeightMm = String(format: "%.2f", rig.sensorHeightMm)
                    filtersText = rig.builtInFilters.joined(separator: ", ")
                    mountMode = rig.mountMode
                }
            }
        }
    }

    private func numericRow(_ title: String, text: Binding<String>) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField("0", text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 90)
        }
    }

    private func saveRig() {
        let filters = filtersText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let parsedAperture = max(10, Double(apertureMm) ?? existingRig?.apertureMm ?? 80)
        let parsedFocalLength = max(10, Double(focalLengthMm) ?? existingRig?.focalLengthMm ?? 480)
        let parsedSensorWidth = max(1, Double(sensorWidthMm) ?? existingRig?.sensorWidthMm ?? 23.5)
        let parsedSensorHeight = max(1, Double(sensorHeightMm) ?? existingRig?.sensorHeightMm ?? 15.6)

        // Preserve explicit telephoto override only if focal length & sensor width were not modified.
        let preservedTelephotoOverride: Double? = {
            guard let existing = existingRig, let override = existing.telephotoOverrideDeg else { return nil }
            let flUnchanged = abs(parsedFocalLength - existing.focalLengthMm) < 0.01
            let swUnchanged = abs(parsedSensorWidth - existing.sensorWidthMm) < 0.01
            return (flUnchanged && swUnchanged) ? override : nil
        }()

        let rig = RigProfile(
            id: existingRig?.id ?? "rig-\(UUID().uuidString)",
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            apertureMm: parsedAperture,
            focalLengthMm: parsedFocalLength,
            sensorWidthMm: parsedSensorWidth,
            sensorHeightMm: parsedSensorHeight,
            builtInFilters: filters,
            mountMode: mountMode,
            supportsDualMode: existingRig?.supportsDualMode ?? false,
            activeOpticsMode: existingRig?.activeOpticsMode ?? .telephoto,
            wideFieldWidthDeg: existingRig?.wideFieldWidthDeg,
            wideFieldHeightDeg: existingRig?.wideFieldHeightDeg,
            telephotoOverrideDeg: preservedTelephotoOverride
        )
        onSave(rig)
        dismiss()
    }
}
