import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// AirFlit: custom passcode themes (.passthm) and Apple Wallet card images,
/// using the AirCard method (AirTraffic via AirliftFFI) — its own delivery
/// channel, not the sparse restore. Rebuilt in the Kixou console style.
struct WorkSlopAirFlitView: View {
    @StateObject private var vm = AirFlitViewModel()
    @State private var walletItem: PhotosPickerItem?
    @State private var showPassthmImporter = false

    private var passcodeDisabled: Bool {
        vm.passthmURL == nil || vm.running || !vm.iosOK || !vm.hasPairingFile
    }

    private var walletDisabled: Bool {
        vm.walletImage == nil
            || vm.walletCardID.trimmingCharacters(in: .whitespaces).isEmpty
            || vm.running || !vm.iosOK || !vm.hasPairingFile
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KixouSpace.section) {
                if !vm.iosOK || !vm.hasPairingFile {
                    warningCard
                }
                passcodeCard
                walletCard
                if vm.running {
                    progressCard
                }
                if let result = vm.result {
                    resultCard(result)
                }
                if !vm.logLines.isEmpty {
                    logCard
                }
            }
            .padding(.horizontal, KixouTheme.gutter)
            .padding(.top, KixouSpace.xs)
            .padding(.bottom, KixouSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(KixouBackground())
        .navigationTitle("AirFlit")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showPassthmImporter,
                      allowedContentTypes: [.passthmFile, .zip]) { result in
            switch result {
            case .success(let url):
                vm.loadPassthm(from: url)
            case .failure:
                break
            }
        }
        .onChange(of: walletItem) { _, item in
            Task {
                if let raw = try? await item?.loadTransferable(type: Data.self),
                   let img = UIImage(data: raw) {
                    vm.walletImage = img
                }
            }
        }
    }

    // MARK: - Warnings

    private var warningCard: some View {
        KixouCard(title: "Avertissements", icon: "exclamationmark.triangle", badge: "À LIRE", badgeTone: .orange) {
            VStack(alignment: .leading, spacing: KixouSpace.s) {
                if !vm.iosOK {
                    Text("AirFlit demande iOS 18.0 – 27.2 bêta 2. Cet appareil tourne sur \(DeviceInfoEx.versionWithBuild).")
                        .font(.system(size: 13))
                        .foregroundStyle(KixouTheme.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !vm.hasPairingFile {
                    Text("Importe d'abord un fichier d'appairage depuis l'onglet WorkSlop.")
                        .font(.system(size: 13))
                        .foregroundStyle(KixouTheme.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - Passcode theme

    private var passcodeCard: some View {
        KixouCard(title: "Thème de code d'accès", icon: "lock.fill") {
            VStack(alignment: .leading, spacing: KixouSpace.m) {
                if vm.passthmURL != nil {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(KixouTheme.green)
                        Text("Thème .passthm chargé : \(vm.passthmFileCount) images de touches.")
                            .font(.system(size: 12))
                            .foregroundStyle(KixouTheme.green)
                    }
                }
                ActionButton(title: vm.passthmURL == nil ? "Importer un thème .passthm" : "Changer de thème .passthm",
                             icon: "doc.zipper",
                             tone: .cyan,
                             filled: false,
                             compact: true) {
                    KixouHaptics.tap()
                    showPassthmImporter = true
                }
                ActionButton(title: "Appliquer le thème", icon: "lock.fill", tone: .cyan) {
                    KixouHaptics.tap()
                    vm.applyPasscodeTheme()
                }
                .disabled(passcodeDisabled)
                .opacity(passcodeDisabled ? 0.5 : 1)
                Text("Écrit dans le cache du clavier TelephonyUI. Verrouille l'iPhone pour voir le nouveau clavier — sans redémarrage.")
                    .font(KixouType.note)
                    .foregroundStyle(KixouTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Wallet skin

    private var walletCard: some View {
        KixouCard(title: "Image de carte Wallet", icon: "creditcard") {
            VStack(alignment: .leading, spacing: KixouSpace.m) {
                WorkSlopField(title: "ID de carte (depuis Wallet)",
                              text: $vm.walletCardID,
                              placeholder: "Identifiant de la carte",
                              mono: true)
                if let img = vm.walletImage {
                    HStack {
                        Spacer()
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                            .frame(height: 100)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        Spacer()
                    }
                }
                PhotosPicker(selection: $walletItem, matching: .images) {
                    HStack(spacing: 6) {
                        Image(systemName: "photo")
                            .font(.system(size: 13, weight: .medium))
                        Text(vm.walletImage == nil ? "Choisir une image de carte" : "Changer l'image")
                            .font(.system(size: 14, weight: .medium))
                    }
                    .frame(maxWidth: .infinity, minHeight: 42)
                    .background(RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous)
                        .fill(KixouTheme.cardRaised))
                    .overlay {
                        RoundedRectangle(cornerRadius: KixouTheme.controlRadius, style: .continuous)
                            .strokeBorder(KixouTheme.stroke, lineWidth: 1)
                    }
                    .foregroundStyle(KixouTheme.text)
                }
                ActionButton(title: "Appliquer l'image Wallet", icon: "creditcard.fill", tone: .cyan) {
                    KixouHaptics.tap()
                    vm.applyWalletSkin()
                }
                .disabled(walletDisabled)
                .opacity(walletDisabled ? 0.5 : 1)
                Text("Écrit l'image dans le dossier .pkpass de la carte et invalide son cache. Force la fermeture de Wallet pour voir le changement — sans redémarrage.")
                    .font(KixouType.note)
                    .foregroundStyle(KixouTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Progress / result / log

    private var progressCard: some View {
        KixouCard(title: "Application",
                  icon: "hourglass",
                  badge: "\(Int(min(1, max(0, vm.progress)) * 100)) %",
                  badgeTone: .cyan) {
            VStack(alignment: .leading, spacing: KixouSpace.s) {
                ProgressView(value: min(1, max(0, vm.progress)))
                    .tint(KixouTheme.accent)
                Text("\(Int(min(1, max(0, vm.progress)) * 100)) %")
                    .font(KixouType.mono(11))
                    .foregroundStyle(KixouTheme.muted)
            }
        }
    }

    private func resultCard(_ result: String) -> some View {
        KixouCard(title: "Résultat",
                  icon: vm.resultOK ? "checkmark.circle" : "xmark.circle",
                  badge: vm.resultOK ? "OK" : "ÉCHEC",
                  badgeTone: vm.resultOK ? .green : .red) {
            Text(result)
                .font(.system(size: 13))
                .foregroundStyle(vm.resultOK ? KixouTheme.green : KixouTheme.red)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var logCard: some View {
        KixouCard(title: "Journal", icon: "terminal") {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(vm.logLines.suffix(60).enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(KixouTheme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
