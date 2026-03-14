import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var controller: LightTorchController

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                VStack(spacing: 12) {
                    Image(systemName: controller.torchLevel > 0 ? "flashlight.on.fill" : "flashlight.off.fill")
                        .font(.system(size: 56))
                        .foregroundStyle(controller.torchLevel > 0 ? .yellow : .secondary)

                    Text("illuminate")
                        .font(.largeTitle.bold())

                    Text(controller.statusText)
                        .font(.headline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 24)

                VStack(spacing: 16) {
                    metricCard(title: "环境光", value: String(format: "%.0f lux", controller.ambientLux), tint: .blue)
                    metricCard(title: "手电筒亮度", value: String(format: "%.0f%%", controller.torchLevel * 100), tint: .orange)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Label("逻辑：检测到环境光时开启手电筒，并随光照强度调整亮度。", systemImage: "lightbulb.max")
                    Label("需使用真机测试；模拟器没有环境光与手电筒能力。", systemImage: "iphone")
                    Label("首次启动请允许相机权限。", systemImage: "camera")
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))

                Button(action: controller.toggleRunning) {
                    Text(controller.isRunning ? "停止检测" : "开始检测")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(controller.isRunning ? Color.red : Color.green)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                }

                Spacer()
            }
            .padding()
            .navigationTitle("环境光手电筒")
            .alert("提示", isPresented: Binding(get: {
                controller.errorMessage != nil
            }, set: { newValue in
                if !newValue { controller.errorMessage = nil }
            })) {
                Button("好") { controller.errorMessage = nil }
            } message: {
                Text(controller.errorMessage ?? "")
            }
        }
        .task {
            if !controller.isRunning {
                await controller.refreshAuthorizationAndStart()
            }
        }
    }

    private func metricCard(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title2.bold())
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }
}

#Preview {
    ContentView()
        .environmentObject(LightTorchController())
}
