import SwiftUI

struct IntroView: View {
    let done: () -> Void
    @State private var step: Int
    @State private var demo = Demo()
    @AccessibilityFocusState private var readingTitle: Bool
    @Environment(\.verticalSizeClass) private var height
    @Environment(\.accessibilityReduceMotion) private var still

    init(step: Int = 0, done: @escaping () -> Void) { self.done = done; _step = State(initialValue: step) }

    private var title: String {
        switch step {
        case 0: L("Welcome to Sukut", "مرحبًا بك في سُكوت")
        case 1: L("Open it in Sukut", "افتحه في سُكوت")
        default: L("Hear the difference", "اسمع الفرق")
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                GeometryReader { space in
                    ScrollView {
                        VStack(spacing: 24) {
                            if step == 0 { WelcomeWave() }
                            Text(title)
                                .font(.largeTitle.bold()).multilineTextAlignment(.center)
                                .accessibilityAddTraits(.isHeader).accessibilityFocused($readingTitle)
                            switch step {
                            case 0:
                                message(L("Sukut removes music from videos while keeping voices. Some instruments may still be audible.",
                                          "يزيل سُكوت الموسيقى من مقاطع الفيديو ويُبقي الكلام. قد يظلّ صوت بعض الآلات مسموعًا."))
                            case 1:
                                source("globe", L("Websites", "المواقع"),
                                       L("Open YouTube and other sites here. iPhone doesn’t let Sukut filter sound in other apps.",
                                         "افتح يوتيوب والمواقع الأخرى هنا. لا يسمح iPhone لسُكوت بترشيح الصوت في التطبيقات الأخرى."))
                                source("play.rectangle.on.rectangle", L("Your videos", "مقاطعك"),
                                       L("Play videos from Gallery or Files. “Filter a file” makes copies without the music.",
                                         "شغّل مقاطعك من المعرض أو من تطبيق «الملفات». ويُعدّ لك «ترشيح ملف» نسخًا بلا موسيقى."))
                            default:
                                DemoCard(demo: demo).id(ObjectIdentifier(demo))
                                    .onDisappear { demo.close(); demo = Demo() }  // after Back it starts anew
                                VStack(alignment: .leading, spacing: 10) {
                                    SectionTitle(L("Choose a mode", "اختر وضع الصوت"))
                                    ModePicker(sukut: .shared, named: false)
                                }
                                Text(Sukut.shared.mode.detail).font(.subheadline).foregroundStyle(Color.detail).multilineTextAlignment(.center)
                                Text(L("Sukut also blocks many ads. Some may still appear, and you can turn this off in Settings.",
                                       "يحجب سُكوت كثيرًا من الإعلانات أيضًا. قد يظهر بعضها، ويمكنك إيقاف الحجب من الإعدادات."))
                                    .font(.subheadline).foregroundStyle(Color.detail).multilineTextAlignment(.center)
                            }
                        }
                        .padding(Theme.margin)
                        .frame(maxWidth: 600, minHeight: space.size.height)
                        .frame(maxWidth: .infinity)
                    }
                    .accessibilityIdentifier("intro-page")
                    .scrollBounceBehavior(.basedOnSize)
                    .id(step)
                }
                .clipped()  // large text must not run through the clock and Skip
                if height != .compact {
                    HStack(spacing: 7) {
                        ForEach(0..<3) { i in
                            Capsule().fill(i == step ? Color.sukut : Color.detail.opacity(0.4))
                                .frame(width: i == step ? 22 : 7, height: 7)
                        }
                    }
                    .accessibilityElement()
                    .accessibilityLabel(L("Page \(step + 1) of 3", "الصفحة \(step + 1) من 3"))
                    .padding(.top, 8)
                }
                Button(step == 2 ? L("Done", "تم") : L("Continue", "متابعة")) {
                    if step == 2 { finish() } else {
                        withAnimation(still ? nil : .easeInOut(duration: 0.2)) { step += 1 }
                        readingTitle = true
                    }
                }
                .buttonStyle(MainButtonStyle()).accessibilityIdentifier("intro-next")
                .padding(.horizontal, Theme.margin).padding(.vertical, height == .compact ? 4 : 18)
                .frame(maxWidth: 600)
            }
            .background(Color.page)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if step > 0 {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(L("Back", "رجوع"), systemImage: "chevron.backward") {
                            step -= 1
                            readingTitle = true
                        }
                    }
                }
                if step < 2 {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(L("Skip", "تخطّي"), action: finish).accessibilityIdentifier("intro-skip")
                    }
                }
            }
        }
        .tint(.sukut)
        .interactiveDismissDisabled()
        .onChange(of: Sukut.shared.mode) { demo.follow(.shared) }
        .onChange(of: Sukut.shared.background) { demo.level() }
    }

    private func finish() {
        Preferences.shared.introSeen = true
        done()
    }

    private func message(_ text: String) -> some View {
        Text(text).font(.title3).foregroundStyle(Color.detail).multilineTextAlignment(.center)
    }

    private func source(_ symbol: String, _ title: String, _ text: String) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Label(title, systemImage: symbol).font(.title3.bold()).foregroundStyle(Color.sukut)
                Text(text).foregroundStyle(Color.detail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A static illustration. Animated pillars are reserved for live playback.
private struct WelcomeWave: View {
    var body: some View {
        ZStack {
            RadialGradient(colors: [Color(uiColor: Theme.rgb(0x16446C)), Color(uiColor: Theme.rgb(0x08162C))],
                           center: .center, startRadius: 0, endRadius: 210)
            Canvas { context, size in
                let mid = size.height / 2
                let colors = [0x53F5CC, 0x80DCFF, 0xAE9BFF].map { Color(uiColor: Theme.rgb($0)) }
                let ink = GraphicsContext.Shading.linearGradient(Gradient(colors: colors), startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0))
                for i in -7...7 {
                    var line = Path()
                    for x in stride(from: CGFloat.zero, through: size.width + 1, by: 1) {
                        let phase = x / size.width * .pi * 2
                        let y = mid + mid * (0.1 * CGFloat(i) * cos(phase) + 0.09 * sin(phase * 2))
                        if x == 0 { line.move(to: CGPoint(x: x, y: y)) } else { line.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    context.opacity = 1 - Double(abs(i)) * 0.08
                    context.stroke(line, with: ink, lineWidth: 1.2)
                }
            }
            Circle().fill(Color(uiColor: Theme.rgb(0x091427)))
                .overlay { Circle().strokeBorder(Color(uiColor: Theme.rgb(0x80DCFF)), lineWidth: 1) }
                .overlay { Image("Mark-blue").resizable().padding(11) }
                .padding(.vertical, 22)
        }
        .frame(height: 174)
        .clipShape(.rect(cornerRadius: Theme.radius))
        .accessibilityHidden(true)
    }
}
