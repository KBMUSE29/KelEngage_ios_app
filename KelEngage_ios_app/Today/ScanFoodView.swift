import SwiftUI

/// Scan a barcode, check the food and set the servings, then Log (F-006). Only the digits leave the phone.
struct ScanFoodView: View {
    /// Opened from Log Food: Describe It Instead goes back there.
    var describe: (() -> Void)? = nil
    let log: (Change) -> Void

    enum Step: Equatable {
        case scanning
        case looking(String)
        case found(String, FoodAnswer.Food)
        case notFound(String)
        case failed(String, message: String)
    }

    @Environment(UploadStore.self) private var uploadStore
    @Environment(\.dismiss) private var dismiss
    @State private var step: Step = .scanning
    @State private var typed = ""
    @State private var servings = 1.0
    @State private var day = Date.now
    @State private var isWritingNote = false

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(title)
                .keyboardDoneButton()
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    if case .found(let digits, let food) = step {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Log") {
                                log(.scannedFood(food.logged(barcode: digits, servings: servings, date: ISO8601.localDay(day))))
                                dismiss()
                            }
                        }
                    }
                }
        }
        .sensoryFeedback(.impact, trigger: step) { _, new in if case .looking = new { true } else { false } }
        .sheet(isPresented: $isWritingNote) {
            LogMealSheet { dismiss() }
        }
        .task(id: step) {
            if case .looking(let digits) = step { await look(up: digits) }
        }
    }

    private var title: String {
        if case .found = step { "Check and Log" } else { "Scan Barcode" }
    }

    @ViewBuilder
    private var content: some View {
        switch step {
        case .scanning: scanner
        case .looking: ProgressView("Looking it up…").frame(maxWidth: .infinity, maxHeight: .infinity)
        case .found(_, let food): FoodForm(food: food, servings: $servings, day: $day, scanAgain: scanAgain)
        case .notFound(let digits):
            ContentUnavailableView {
                Label("Not in the Food Databases", systemImage: "barcode")
            } description: {
                Text("Barcode \(digits) isn't listed, or has no calories listed.")
            } actions: {
                Button("Describe It Instead") { if let describe { dismiss(); describe() } else { isWritingNote = true } }.buttonStyle(.borderedProminent)
                Button("Scan Again", action: scanAgain)
            }
        case .failed(let digits, let message):
            ContentUnavailableView {
                Label("Couldn't Look It Up", systemImage: "wifi.exclamationmark")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { step = .looking(digits) }.buttonStyle(.borderedProminent)
                Button("Scan Again", action: scanAgain)
            }
        }
    }

    private var scanner: some View {
        VStack(spacing: 0) {
            #if os(iOS)
            BarcodeCamera { step = .looking($0) }
            #endif
            HStack {
                TextField("Or type the barcode number", text: $typed)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                    .textFieldStyle(.roundedBorder)
                Button("Look Up") {
                    if let digits = Barcode.digits(typed) { step = .looking(digits) }
                }
                .disabled(Barcode.digits(typed).map { Barcode.hasValidCheckDigit($0) } != true)
            }
            .padding()
        }
    }

    private func scanAgain() {
        servings = 1
        typed = ""
        step = .scanning
    }

    private func look(up digits: String) async {
        guard let api = uploadStore.companion else { step = .failed(digits, message: uploadStore.configurationProblem ?? "Set up the Companion in Settings."); return }
        do {
            let result = try await api.food(digits)
            guard !Task.isCancelled else { return }
            if case .found(let food) = result { step = .found(digits, food) } else { step = .notFound(digits) }
        } catch {
            if !Task.isCancelled { step = .failed(digits, message: error.localizedDescription) }
        }
    }
}

struct FoodForm: View {
    let food: FoodAnswer.Food
    @Binding var servings: Double
    @Binding var day: Date
    let scanAgain: () -> Void

    var body: some View {
        let total = food.logged(barcode: "", servings: servings, date: "")
        Form {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(food.name).font(.headline)
                    if let quantity = food.quantity { Text("Each: \(quantity)").font(.subheadline).foregroundStyle(.secondary) }
                }
                Stepper(value: $servings, in: 0.25...50, step: 0.25) {
                    LabeledContent("Servings", value: servings.formatted(.number.precision(.fractionLength(0...2))))
                }
            }
            LogDayRow(day: $day)
            Section {
                LabeledContent("Calories") { Text(total.calories, format: .number.precision(.fractionLength(0))).font(.title2.bold().monospacedDigit()) }
                LabeledContent("Protein", value: Self.grams(total.protein))
                LabeledContent("Carbs", value: Self.grams(total.carbs))
                LabeledContent("Fat", value: Self.grams(total.fat))
            } footer: {
                Text("Check that this is what you ate. Log saves it in Kel Engage without asking again.")
            }
            Section { Button("Scan Again", action: scanAgain) }
        }
    }

    private static func grams(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...1))) + " g" }
}

#if os(iOS)
import AVFoundation
import Vision
import VisionKit

/// The iPhone's built-in scanner, or why it can't be used.
struct BarcodeCamera: View {
    let onDigits: (String) -> Void
    @State private var isAllowed: Bool?

    var body: some View {
        Group {
            if !DataScannerViewController.isSupported {
                ContentUnavailableView("No Scanner", systemImage: "camera", description: Text("This device can't scan. Type the barcode number instead."))
            } else if isAllowed == false {
                ContentUnavailableView {
                    Label("Camera Access Is Off", systemImage: "camera")
                } description: {
                    Text("Turn on Camera for Kel Engage in the iPhone's Settings, or type the barcode number.")
                } actions: {
                    if let url = URL(string: UIApplication.openSettingsURLString) { Link("Open Settings", destination: url) }
                }
            } else if isAllowed == true {
                ScannerController(onDigits: onDigits)
                    .overlay(alignment: .top) {
                        Text("Point at the barcode").padding(8).background(.regularMaterial, in: .capsule).padding()
                    }
            } else {
                Color.black
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { isAllowed = await AVCaptureDevice.requestAccess(for: .video) }
    }
}

private struct ScannerController: UIViewControllerRepresentable {
    let onDigits: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onDigits: onDigits) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.ean13, .ean8, .upce])], qualityLevel: .balanced, recognizesMultipleItems: false, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        if !scanner.isScanning { try? scanner.startScanning() }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private let onDigits: (String) -> Void
        private var isDone = false

        init(onDigits: @escaping (String) -> Void) { self.onDigits = onDigits }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !isDone else { return }
            for case .barcode(let code) in addedItems {
                // UPC-A codes arrive as EAN-13 with a leading 0, which the lookup accepts.
                guard let payload = code.payloadStringValue,
                      let digits = Barcode.digits(payload, isUPCE: code.observation.symbology == .upce) else { continue }
                isDone = true
                dataScanner.stopScanning()
                onDigits(digits)
                return
            }
        }
    }
}
#endif

#Preview("Found") {
    @Previewable @State var servings = 1.5
    NavigationStack {
        FoodForm(food: .init(items: [.init(name: "Greek Yogurt (Fage)", quantity: "1 serving (170 g)")], calories: 90, protein: 18, carbs: 5, fat: 0), servings: $servings, day: .constant(.now), scanAgain: {})
    }
}
