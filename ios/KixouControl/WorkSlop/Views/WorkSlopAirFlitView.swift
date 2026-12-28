import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// AirFlit: custom passcode themes (.passthm) and Apple Wallet card images,
/// using the AirCard method (AirTraffic via AirliftFFI) — its own delivery
/// channel, not the sparse restore.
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
        List {
            if !vm.iosOK || !vm.hasPairingFile {
                Section {
                    if !vm.iosOK {
                        Label(T("AirFlit demande iOS 18.0 – 27.2 bêta 2. Cet appareil tourne sur %@.", String(describing: DeviceInfoEx.versionWithBuild)),
                              systemImage: "exclamationmark.triangle")
                            .font(.subheadline)
                            .foregroundStyle(KixouTheme.orange)
                    }
                    if !vm.hasPairingFile {
                        Label(T("Importez d'abord un fichier de pairage depuis l'onglet Tweaks."),
                              systemImage: "key")
                            .font(.subheadline)
                            .foregroundStyle(KixouTheme.orange)
                    }
                } header: {
                    Text("Avertissements")
                }
            }

            Section {
                if vm.passthmURL != nil {
                    Label(T("Thème .passthm chargé : %@ images de touches.", String(describing: vm.passthmFileCount)),
                          systemImage: "checkmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(KixouTheme.green)
                }
                Button {
                    KixouHaptics.tap()
                    showPassthmImporter = true
                } label: {
                    Label(vm.passthmURL == nil ? T("Importer un thème .passthm") : T("Changer de thème .passthm"),
                          systemImage: "doc.zipper")
                }
                Button {
                    KixouHaptics.tap()
                    vm.applyPasscodeTheme()
                } label: {
                    Label(T("Appliquer le thème"), systemImage: "lock.fill")
                }
                .disabled(passcodeDisabled)
            } header: {
                Text(T("Thème de code d'accès"))
            } footer: {
                Text(T("Écrit dans le cache du clavier TelephonyUI. Verrouille l'iPhone pour voir le nouveau clavier — sans redémarrage."))
            }

            Section {
                TextField(T("Identifiant de la carte"), text: $vm.walletCardID)
                    .font(.body.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if let img = vm.walletImage {
                    HStack {
                        Spacer()
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 120)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        Spacer()
                    }
                }
                PhotosPicker(selection: $walletItem, matching: .images) {
                    Label(vm.walletImage == nil ? T("Choisir une image de carte") : T("Changer l'image"),
                          systemImage: "photo")
                }
                Button {
                    KixouHaptics.tap()
                    vm.applyWalletSkin()
                } label: {
                    Label(T("Appliquer l'image Wallet"), systemImage: "creditcard.fill")
                }
                .disabled(walletDisabled)
            } header: {
                Text(T("Image de carte Wallet"))
            } footer: {
                Text(T("Écrit l'image dans le dossier .pkpass de la carte et invalide son cache. Force la fermeture de Wallet pour voir le changement — sans redémarrage."))
            }

            if vm.running {
                Section {
                    ProgressView(value: min(1, max(0, vm.progress)))
                    Text("\(Int(min(1, max(0, vm.progress)) * 100)) %")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(KixouTheme.secondary)
                } header: {
                    Text("Application")
                }
            }

            if let result = vm.result {
                Section(T("Résultat")) {
                    Text(result)
                        .font(.subheadline)
                        .foregroundStyle(vm.resultOK ? KixouTheme.green : KixouTheme.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !vm.logLines.isEmpty {
                Section(T("Journal")) {
                    ForEach(Array(vm.logLines.suffix(60).enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.caption.monospaced())
                            .foregroundStyle(KixouTheme.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("AirFlit")
        .navigationBarTitleDisplayMode(.large)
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
}
