package com.ahmed.mangahub.ads

import android.app.Activity
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.view.View
import com.startapp.sdk.ads.banner.Banner
import com.startapp.sdk.ads.banner.BannerListener
import com.startapp.sdk.adsbase.Ad
import com.startapp.sdk.adsbase.StartAppAd
import com.startapp.sdk.adsbase.StartAppSDK
import com.startapp.sdk.adsbase.adlisteners.AdDisplayListener
import com.startapp.sdk.adsbase.adlisteners.AdEventListener
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

/**
 * Start.io خفيف فقط: بانر + مكافأة اختيارية.
 * Splash وReturn معطّلان في إعدادات SDK نفسها (disableSplash +
 * setReturnAdsEnabled(false))، ولا Interstitial إطلاقًا، ولا
 * تهيئة تلقائية (StartAppInitProvider محذوف من المانيفست) —
 * SDK لا يبدأ إلا بعد وصول إعدادات ads.json وتفعيلها.
 */
object AdsPlugin {
    private var channel: MethodChannel? = null
    private var initializedAppId: String? = null

    fun register(engine: FlutterEngine, activity: Activity) {
        val ch = MethodChannel(engine.dartExecutor.binaryMessenger, "mangahub/ads")
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "init" -> {
                    val appId = call.argument<String>("appId") ?: ""
                    val testMode = call.argument<Boolean>("testMode") ?: false
                    initSdk(activity, appId, testMode) { ok, detail ->
                        activity.runOnUiThread {
                            result.success(mapOf("ok" to ok, "detail" to detail))
                        }
                    }
                }
                "showRewarded" -> showRewarded(activity, result)
                else -> result.notImplemented()
            }
        }
        engine.platformViewsController.registry.registerViewFactory(
            "mangahub/banner", BannerFactory(activity)
        )
    }

    /**
     * التهيئة حسب وثائق Start.io الرسمية: setTestAdsEnabled قبل
     * initParams، ولا نطلب إعلانات إلا بعد setCallback («ready to
     * request ads»). قبل v1.4.2 كنا ننشئ البانر فور init() المتزامنة
     * قبل جاهزية SDK فكان يفشل بـ«لا إعلان متاح» حتى في الاختبار.
     */
    private fun initSdk(
        activity: Activity,
        appId: String,
        testMode: Boolean,
        done: (Boolean, String) -> Unit
    ) {
        if (appId.isBlank()) {
            done(false, "empty-app-id")
            return
        }
        if (initializedAppId == appId) {
            try { StartAppSDK.setTestAdsEnabled(testMode) } catch (_: Throwable) {}
            done(true, "already-initialized testMode=$testMode")
            return
        }
        var replied = false
        fun reply(ok: Boolean, detail: String) {
            if (!replied) {
                replied = true
                done(ok, detail)
            }
        }
        try {
            StartAppAd.disableSplash()
            StartAppAd.disableAutoInterstitial()
            StartAppSDK.setTestAdsEnabled(testMode)
            StartAppSDK.initParams(activity.applicationContext, appId)
                .setReturnAdsEnabled(false)
                .setCallback {
                    try {
                        StartAppSDK.setTestAdsEnabled(testMode)
                        StartAppSDK.enableReturnAds(false)
                    } catch (_: Throwable) {}
                    initializedAppId = appId
                    reply(true, "sdk-ready testMode=$testMode")
                }
                .init()
            // مهلة أمان: إن لم يصل callback نُبلغ بالسبب بدل صمت.
            Handler(Looper.getMainLooper()).postDelayed({
                if (initializedAppId != appId) {
                    reply(false, "sdk-init-callback-timeout-20s testMode=$testMode")
                }
            }, 20_000)
        } catch (e: Throwable) {
            reply(false, "sdk-init-exception: ${e.javaClass.simpleName}: ${e.message}")
        }
    }

    private fun showRewarded(activity: Activity, result: MethodChannel.Result) {
        if (initializedAppId == null) {
            result.success(false)
            return
        }
        var completed = false
        var replied = false
        fun reply(value: Boolean) {
            if (!replied) {
                replied = true
                activity.runOnUiThread { result.success(value) }
            }
        }
        try {
            val ad = StartAppAd(activity)
            ad.setVideoListener { completed = true }
            ad.loadAd(
                StartAppAd.AdMode.REWARDED_VIDEO,
                object : AdEventListener {
                    override fun onReceiveAd(ad: Ad) {
                        val shown = ad.let {
                            (it as? StartAppAd)?.showAd(object : AdDisplayListener {
                                override fun adHidden(ad: Ad) = reply(completed)
                                override fun adDisplayed(ad: Ad) {}
                                override fun adClicked(ad: Ad) {}
                                override fun adNotDisplayed(ad: Ad) = reply(false)
                            }) ?: false
                        }
                        if (!shown) reply(false)
                    }

                    override fun onFailedToReceiveAd(ad: Ad?) {
                        channel?.invokeMethod(
                            "rewardedFailed",
                            ad?.errorMessage ?: "no-error-message"
                        )
                        reply(false)
                    }
                }
            )
        } catch (_: Throwable) {
            reply(false)
        }
    }

    private class BannerFactory(private val activity: Activity) :
        PlatformViewFactory(StandardMessageCodec.INSTANCE) {
        override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
            return BannerView(activity)
        }
    }

    private class BannerView(activity: Activity) : PlatformView {
        private val handler = Handler(Looper.getMainLooper())
        private var disposed = false
        private var attempt = 0
        private val banner: Banner = Banner(
            activity,
            object : BannerListener {
                override fun onReceiveAd(view: View) {
                    attempt = 0
                    try { banner.showBanner() } catch (_: Throwable) {}
                    channel?.invokeMethod("bannerLoaded", null)
                }

                override fun onFailedToReceiveAd(view: View) {
                    // سبب SDK الحقيقي كما هو، لا رسالة عامة.
                    val detail = try {
                        banner.errorMessage
                    } catch (_: Throwable) {
                        null
                    } ?: "no-error-message"
                    channel?.invokeMethod("bannerFailed", detail)
                    scheduleRetry()
                }

                override fun onImpression(view: View) {}
                override fun onClick(view: View) {}
            }
        )

        init {
            banner.layoutParams = android.widget.FrameLayout.LayoutParams(
                android.widget.FrameLayout.LayoutParams.MATCH_PARENT,
                (50 * activity.resources.displayMetrics.density).toInt()
            )
            // طلب صريح بعد الإنشاء (الوثائق: loadAd) — الاعتماد على
            // الإنشاء وحده لم يكن كافيًا داخل PlatformView.
            handler.post { if (!disposed) try { banner.loadAd() } catch (_: Throwable) {} }
        }

        /** إعادة محاولة معقولة: 30ث ثم 60ث ثم كل 90ث، حتى النجاح/الإغلاق. */
        private fun scheduleRetry() {
            if (disposed) return
            attempt++
            val delay = when (attempt) {
                1 -> 30_000L
                2 -> 60_000L
                else -> 90_000L
            }
            handler.postDelayed({
                if (!disposed) try { banner.loadAd() } catch (_: Throwable) {}
            }, delay)
        }

        override fun getView(): View = banner
        override fun dispose() {
            disposed = true
            handler.removeCallbacksAndMessages(null)
            try {
                banner.hideBanner()
            } catch (_: Throwable) {
            }
        }
    }
}
