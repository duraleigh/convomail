package com.clayaiken.precis

import android.content.Context
import android.os.Build

/**
 * The colors the phone made from its wallpaper (Android 12 and later), read
 * by name so that a phone that lacks some of them simply leaves them out.
 * Android 14 and later give each color role outright ("system_primary_light");
 * Android 12 and 13 give the five ranges the roles are picked from
 * ("system_accent1_500").
 */
object Look {
    private val roles = listOf(
        "primary", "on_primary", "primary_container", "on_primary_container",
        "secondary", "on_secondary", "secondary_container", "on_secondary_container",
        "tertiary", "on_tertiary", "tertiary_container", "on_tertiary_container",
        "error", "on_error", "error_container", "on_error_container",
        "surface", "on_surface", "surface_dim", "surface_bright",
        "surface_container_lowest", "surface_container_low", "surface_container",
        "surface_container_high", "surface_container_highest",
        "on_surface_variant", "outline", "outline_variant"
    )
    private val ranges = listOf("accent1", "accent2", "accent3", "neutral1", "neutral2")
    private val steps = listOf(0, 10, 50, 100, 200, 300, 400, 500, 600, 700, 800, 900, 1000)

    fun colors(context: Context): Map<String, Long>? {
        if (Build.VERSION.SDK_INT < 31) return null
        val res = context.resources
        val out = HashMap<String, Long>()
        fun take(name: String) {
            val id = res.getIdentifier(name, "color", "android")
            if (id == 0) return
            try {
                out[name] = context.getColor(id).toLong() and 0xFFFFFFFFL
            } catch (_: Exception) {
            }
        }
        for (r in roles) {
            take("system_${r}_light")
            take("system_${r}_dark")
        }
        for (r in ranges) for (s in steps) take("system_${r}_$s")
        return if (out.isEmpty()) null else out
    }
}
