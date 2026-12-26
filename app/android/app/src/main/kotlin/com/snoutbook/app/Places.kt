package com.snoutbook.app

import android.content.Context
import android.location.Address
import android.location.Geocoder
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.util.Locale
import java.util.concurrent.Executors
import kotlin.math.cos

/**
 * Where a place somebody types is, for lib/features/map/data/place_search.dart: the
 * Android half of ios/Runner/Places.swift. The geocoding package can't search inside an
 * area, and without one "Sector 18" is anywhere in India.
 */
object Places {
    private const val MOST = 6
    private const val METRES_PER_DEGREE = 111_000.0

    private val background = Executors.newSingleThreadExecutor()

    fun register(context: Context, messenger: BinaryMessenger) {
        val main = Handler(Looper.getMainLooper())
        MethodChannel(messenger, "snoutbook/places").setMethodCallHandler { call, result ->
            if (call.method != "findPlaces") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val text = call.argument<String>("text").orEmpty()
            val lat = call.argument<Double>("lat")
            val lon = call.argument<Double>("lon")
            val metres = call.argument<Double>("metres")
            background.execute {
                try {
                    val places = find(context, text, lat, lon, metres).map(::parts)
                    main.post { result.success(places) }
                } catch (e: IOException) {
                    main.post { result.error("lookup-failed", null, null) }
                } catch (e: IllegalArgumentException) {
                    main.post { result.error("bad-args", null, null) }
                }
            }
        }
    }

    /** Inside the area first; anywhere when nothing there is called so. */
    @Suppress("DEPRECATION") // The version with a listener needs Android 13.
    private fun find(
        context: Context,
        text: String,
        lat: Double?,
        lon: Double?,
        metres: Double?,
    ): List<Address> {
        // In English on every phone: everybody reads the words this phone saves.
        val geocoder = Geocoder(context, Locale("en", "IN"))
        if (lat != null && lon != null && metres != null) {
            val up = metres / 2 / METRES_PER_DEGREE
            val side = up / cos(Math.toRadians(lat)).coerceAtLeast(0.1)
            val near = geocoder.getFromLocationName(
                text,
                MOST,
                (lat - up).coerceAtLeast(-90.0),
                (lon - side).coerceAtLeast(-180.0),
                (lat + up).coerceAtMost(90.0),
                (lon + side).coerceAtMost(180.0),
            )
            if (!near.isNullOrEmpty()) return near
        }
        return geocoder.getFromLocationName(text, MOST).orEmpty()
    }

    private fun parts(a: Address): Map<String, Any?> {
        // The feature is often only a house number.
        val name = listOf(a.featureName, a.thoroughfare, a.subLocality, a.locality, a.adminArea)
            .firstOrNull { it != null && it != a.subThoroughfare && it.any(Char::isLetter) }
        return mapOf(
            "name" to name,
            "number" to a.subThoroughfare,
            "lat" to a.latitude,
            "lon" to a.longitude,
            "address" to a.getAddressLine(0),
            "street" to a.thoroughfare,
            "subLocality" to a.subLocality,
            "locality" to a.locality,
            "subAdministrativeArea" to a.subAdminArea,
            "administrativeArea" to a.adminArea,
        )
    }
}
