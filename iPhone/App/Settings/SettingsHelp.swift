import SwiftUI

struct SettingsHelp: View {
    var body: some View {
        ScrollView {
            VStack(spacing: Theme.gap) {
                answer(L("No sound", "لا أسمع صوتًا"),
                       L("Check the volume and the video’s mute button. Sukut stays silent while it prepares the sound. If it can’t filter the sound, turn Sukut off to hear the original.",
                         "تحقّق من مستوى الصوت وزرّ الكتم في الفيديو. يكتم سُكوت الصوت أثناء تجهيزه. إذا تعذّر ترشيحه، أوقف سُكوت لسماع الصوت الأصلي."))
                answer(L("Full screen shows a muted speaker", "يظهر مكبّر الصوت مكتومًا في ملء الشاشة"),
                       L("That button belongs to the website’s original sound, which stays muted while Sukut is on. Use the volume buttons on your iPhone for the filtered sound.",
                         "يخصّ هذا الزرّ الصوت الأصلي للموقع، وهو يبقى مكتومًا ما دام سُكوت يعمل. اضبط الصوت المُرشَّح بزرّي الصوت في الـ iPhone."))
                answer(L("Copies of your files", "نسخ من ملفاتك"),
                       L("Tap “Filter a file” on Home and add videos or recordings. Each can have its own mode, amplification and length. Sukut makes new copies, and you choose where to save them. If you open another app meanwhile, the copies continue as long as iOS allows it, or when you return.",
                         "اضغط «ترشيح ملف» في الصفحة الرئيسية وأضف مقاطع أو تسجيلات. لكل ملف وضعه وتضخيمه وطوله. يُعدّ سُكوت نسخًا جديدة، وأنت تختار أين تحفظها. إذا فتحت تطبيقًا آخر أثناء ذلك، يستمر إعداد النسخ ما دام iOS يسمح به، أو يُستأنف عند عودتك."))
                answer(L("Copy-protected sound", "صوت محمي من النسخ"),
                       L("Some sites protect their audio. Sukut can’t filter it, so it stays muted while Sukut is on.",
                         "تحمي بعض المواقع الصوت من النسخ. لا يستطيع سُكوت ترشيحه، فيبقى مكتومًا ما دام سُكوت يعمل."))
                answer(L("Why can’t I use Sukut in other apps?", "لماذا لا يعمل سُكوت في التطبيقات الأخرى؟"),
                       L("iPhone doesn’t let Sukut filter another app’s sound. Open the website in Sukut or play your own video here.",
                         "لا يسمح iPhone لسُكوت بترشيح صوت تطبيق آخر. افتح الموقع في سُكوت أو شغّل أحد مقاطعك هنا."))
                answer(L("Why do I still see ads?", "لماذا ما زلت أرى إعلانات؟"),
                       L("Check that ad blocking is on and the site isn’t on your exceptions list. Some ads look like regular videos to the browser and may get through.",
                         "تأكّد من تشغيل حجب الإعلانات ومن أن الموقع ليس ضمن الاستثناءات. قد تظهر بعض الإعلانات لأن المتصفّح لا يميّزها عن مقاطع الفيديو العادية."))
                answer(L("Signing in with Google", "تسجيل الدخول باستخدام Google"),
                       L("Google may refuse sign-in inside an app’s browser. You can watch many YouTube videos here without signing in.",
                         "قد ترفض Google تسجيل الدخول من متصفّح داخل تطبيق. يمكنك مشاهدة كثير من مقاطع يوتيوب هنا دون تسجيل الدخول."))
                answer(L("Battery and heat", "البطارية والحرارة"),
                       L("Filtering sound uses extra power and can warm up your iPhone. Pause playback to give it a break.",
                         "يستهلك ترشيح الصوت طاقة إضافية وقد يسخن الهاتف. أوقف التشغيل مؤقتًا ليتسنّى له أن يبرد."))
            }
            .padding(Theme.margin).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(Color.page)
        .navigationTitle(L("Help", "المساعدة"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func answer(_ title: String, _ text: String) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                Text(text).foregroundStyle(Color.detail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
