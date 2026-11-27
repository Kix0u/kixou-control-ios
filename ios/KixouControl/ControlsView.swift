import SwiftUI

struct ControlsView: View {
    @EnvironmentObject var api: KixouAPI
    @State private var brightness: Double = 70
    @State private var volume: Double = 50
    @State private var hardLock = false
    @State private var audioMute = false
    @State private var btOff = false
    @State private var camOff = false
    @State private var rgbOff = false
    @State private var mouseBlock = false
    @State private var kbBlock = false

    var body: some View {
        NavigationStack {
            List {
                Section("Écrans") {
                    HStack {
                        Button("Éteindre écrans") { Task { await api.setScreen(on: false) } }
                            .buttonStyle(.bordered)
                        Spacer()
                        Button("Allumer écrans") { Task { await api.setScreen(on: true) } }
                            .buttonStyle(.borderedProminent)
                    }
                    Toggle("Verrouillage strict (Hard-Lock)", isOn: $hardLock)
                        .onChange(of: hardLock) { _, v in Task { await api.setHardLock(v) } }
                    VStack(alignment: .leading) {
                        Text("Luminosité : \(Int(brightness))%")
                        Slider(value: $brightness, in: 0...100, step: 5) { editing in
                            if !editing { Task { await api.setBrightness(Int(brightness)) } }
                        }
                    }
                }

                Section("Média & Audio") {
                    VStack(alignment: .leading) {
                        Text("Volume : \(Int(volume))%")
                        Slider(value: $volume, in: 0...100, step: 2) { editing in
                            if !editing { Task { await api.setVolume(Int(volume)) } }
                        }
                    }
                    HStack(spacing: 16) {
                        Spacer()
                        Button { Task { await api.sendMediaKey("prev") } } label: { Image(systemName: "backward.fill") }
                        Button { Task { await api.sendMediaKey("play_pause") } } label: { Image(systemName: "playpause.fill") }
                        Button { Task { await api.sendMediaKey("next") } } label: { Image(systemName: "forward.fill") }
                        Spacer()
                    }
                    .buttonStyle(.bordered)
                    Toggle("Couper le son (Mute)", isOn: $audioMute)
                        .onChange(of: audioMute) { _, v in Task { await api.setAudioMute(v) } }
                }

                Section("Périphériques") {
                    Toggle("Couper Bluetooth", isOn: $btOff)
                        .onChange(of: btOff) { _, v in Task { await api.setBluetooth(v) } }
                    Toggle("Couper Webcam", isOn: $camOff)
                        .onChange(of: camOff) { _, v in Task { await api.setWebcam(v) } }
                    Toggle("Blackout RGB", isOn: $rgbOff)
                        .onChange(of: rgbOff) { _, v in Task { await api.setRgbBlackout(v) } }
                    Toggle("Bloquer Souris", isOn: $mouseBlock)
                        .onChange(of: mouseBlock) { _, v in Task { await api.setMouseBlock(v) } }
                    Toggle("Bloquer Clavier", isOn: $kbBlock)
                        .onChange(of: kbBlock) { _, v in Task { await api.setKeyboardBlock(v) } }
                }

                Section("Trackpad & Fichiers") {
                    NavigationLink("Ouvrir Trackpad & Dropzone") {
                        TrackpadDropzoneView()
                    }
                }

                Section("Presse-papiers & Aperçu écran") {
                    TextField("Texte à envoyer au PC", text: $api.clipboardText)
                    HStack {
                        Button("Lire PC") { Task { await api.fetchClipboard() } }
                        Spacer()
                        Button("Envoyer au PC") { Task { await api.pushClipboard(api.clipboardText) } }
                    }
                    Button("Capturer l'écran du PC") { Task { await api.fetchScreenFrame() } }
                    if let img = api.screenImage {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
            .navigationTitle("Contrôles PC")
        }
    }
}
