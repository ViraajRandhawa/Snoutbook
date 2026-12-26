package com.snoutbook.app

import android.content.Context
import android.location.Address
import android.location.Geocoder
import android.os.Build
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
    private const val METRES_PER_DEGREE = 111_000.0

    /** Below Android 13 a search blocks its thread, without a signal for a long time. */
    private val background = Executors.newCachedThreadPool()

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
            val most = call.argument<Int>("most") ?: 6
            if (text.isEmpty() || lat == null || lon == null || metres == null) {
                result.error("bad-args", null, null)
                return@setMethodCallHandler
            }
            // In English on every phone: everybody reads the words this phone saves.
            val geocoder = Geocoder(context, Locale("en", "IN"))
            val area = Area.around(lat, lon, metres)
            // Inside the area first, then anywhere: the list also offers a far place that is
            // called exactly so.
            ask(geocoder, text, most, area) { near ->
                ask(geocoder, text, most, null) { anywhere ->
                    main.post {
                        if (near == null && anywhere == null) {
                            result.error("lookup-failed", null, null)
                        } else {
                            result.success((near.orEmpty() + anywhere.orEmpty()).map(::parts))
                        }
                    }
                }
            }
        }
    }

    private class Area(val south: Double, val west: Double, val north: Double, val east: Double) {
        companion object {
            fun around(lat: Double, lon: Double, metres: Double): Area {
                val up = metres / 2 / METRES_PER_DEGREE
                val side = up / cos(Math.toRadians(lat)).coerceAtLeast(0.1)
                return Area(
                    (lat - up).coerceAtLeast(-90.0),
                    (lon - side).coerceAtLeast(-180.0),
                    (lat + up).coerceAtMost(90.0),
                    (lon + side).coerceAtMost(180.0),
                )
            }
        }
    }

    /** [then] gets null when the question failed. */
    private fun ask(
        geocoder: Geocoder,
        text: String,
        most: Int,
        area: Area?,
        then: (List<Address>?) -> Unit,
    ) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val listener = object : Geocoder.GeocodeListener {
                override fun onGeocode(addresses: MutableList<Address>) = then(addresses)

                override fun onError(errorMessage: String?) = then(null)
            }
            if (area == null) {
                geocoder.getFromLocationName(text, most, listener)
            } else {
                geocoder.getFromLocationName(
                    text, most, area.south, area.west, area.north, area.east, listener,
                )
            }
            return
        }
        background.execute {
            @Suppress("DEPRECATION") // The version with a listener needs Android 13.
            val found = try {
                if (area == null) {
                    geocoder.getFromLocationName(text, most).orEmpty()
                } else {
                    geocoder.getFromLocationName(
                        text, most, area.south, area.west, area.north, area.east,
                    ).orEmpty()
                }
            } catch (e: IOException) {
                null
            }
            then(found)
        }
    }

    /** Which of the names becomes the place's is decided in Dart. */
    private fun parts(a: Address): Map<String, Any?> = mapOf(
        "name" to a.featureName,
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
