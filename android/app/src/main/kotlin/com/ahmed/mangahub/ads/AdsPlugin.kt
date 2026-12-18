package com.ahmed.mangahub.ads

import android.app.Activity
import android.content.Context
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
                    result.success(initSdk(activity, appId, testMode))
                }
                "showRewarded" -> showRewarded(activity, result)
                else -> result.notImplemented()
            }
        }
        engine.platformViewsController.registry.registerViewFactory(
            "mangahub/banner", BannerFactory(activity)
        )
    }

    private fun initSdk(activity: Activity, appId: String, testMode: Boolean): Boolean {
        if (appId.isBlank()) return false
        if (initializedAppId == appId) {
            StartAppSDK.setTestAdsEnabled(testMode)
            return true
        }
        return try {
            // قبل التهيئة: لا Splash ولا Return ولا Auto-Interstitial.
            StartAppAd.disableSplash()
            StartAppAd.disableAutoInterstitial()
            StartAppSDK.setTestAdsEnabled(testMode)
            StartAppSDK.initParams(activity.applicationContext, appId)
                .setReturnAdsEnabled(false)
                .init()
            StartAppSDK.enableReturnAds(false)
            initializedAppId = appId
            true
        } catch (_: Throwable) {
            false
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

                    override fun onFailedToReceiveAd(ad: Ad?) = reply(false)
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
        private val banner: Banner = Banner(
            activity,
            object : BannerListener {
                override fun onReceiveAd(view: View) {
                    try { banner.showBanner() } catch (_: Throwable) {}
                    channel?.invokeMethod("bannerLoaded", null)
                }

                override fun onFailedToReceiveAd(view: View) {
                    channel?.invokeMethod("bannerFailed", null)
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
        }

        override fun getView(): View = banner
        override fun dispose() {
            try {
                banner.hideBanner()
            } catch (_: Throwable) {
            }
        }
    }
}
