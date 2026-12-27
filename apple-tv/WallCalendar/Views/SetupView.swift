import SwiftUI

struct SetupView: View {
    @Environment(AppModel.self) private var model
    @State private var link = ""
    @State private var problem: String?
    @State private var isChecking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 34) {
            Text("Connect your wall calendar").font(.round(64, .bold))
            VStack(alignment: .leading, spacing: 14) {
                step(1, "On your phone, open Home Assistant, then Settings, Devices & services, E-Ink Calendar.")
                step(2, "Choose Configure, then Links and token, and copy the iPad or Raspberry Pi link.")
                step(3, "Click the box below. Your iPhone offers to be the keyboard: paste the link there.")
            }
            TextField("http://192.168…/eink_calendar/…", text: $link)
                .font(.round(30)).autocorrectionDisabled().textInputAutocapitalization(.never)
                .textContentType(.URL).keyboardType(.URL)
                .onSubmit(connect)
            HStack(spacing: 24) {
                Button(isChecking ? "Connecting…" : "Connect", action: connect).disabled(link.isEmpty || isChecking)
                Button("Try it with a sample calendar") { model.useSample() }
            }
            .font(.round(32, .medium)).buttonStyle(TVButton(isOn: true, pad: 32))
            Text(problem ?? " ").font(.round(28)).foregroundStyle(Theme.coral)
        }
        .frame(maxWidth: 1400, alignment: .leading)
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 20) {
            Text("\(n)").font(.round(32, .bold)).foregroundStyle(Theme.sun)
            Text(text).font(.round(30))
        }
    }

    private func connect() {
        guard !link.isEmpty, !isChecking else { return }
        isChecking = true
        problem = nil
        Task {
            problem = await model.connect(link)
            isChecking = false
        }
    }
}
