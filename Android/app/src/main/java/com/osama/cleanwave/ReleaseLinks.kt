package com.osama.cleanwave

internal object ReleaseLinks {
    /** How to activate on the phone, in Arabic and in English. */
    private const val ACTIVATION_VIDEO_AR = "https://youtube.com/shorts/slTiK5ZWiCY"
    private const val ACTIVATION_VIDEO_EN = "https://youtube.com/shorts/27cqn-p_nL4"
    fun activationVideo(arabic: Boolean) = if (arabic) ACTIVATION_VIDEO_AR else ACTIVATION_VIDEO_EN
    const val SUPPORT_EMAIL = "altarafiyah@gmail.com"
    const val PRIVACY_POLICY = "https://altarafiyah.github.io/Sukut/privacy.html"
    /** Sukut for Windows (Store ID 9NL67C3CS7QR) and for Ubuntu/Linux (snap). */
    const val MICROSOFT_STORE = "https://apps.microsoft.com/detail/9NL67C3CS7QR"
    const val SNAP_STORE = "https://snapcraft.io/sukut"
}
