package com.abdou.keymapper

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.graphics.Color
import android.graphics.Path
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.View
import android.widget.TextView
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.DisplayMetrics
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.widget.Toast
import org.json.JSONObject

class KeyService : AccessibilityService() {
    companion object {
        @JvmStatic
        var inst: KeyService? = null
    }

    class Pt(val x: Float, val y: Float)
    class Cfg(
        val keys: Map<Int, Pt>, val joy: Pt?, val joyR: Float,
        val look: Pt?, val lookR: Float, val sens: Float, val ml: Pt?, val mr: Pt?
    )

    private class Ptr(var x: Float, var y: Float, var tx: Float, var ty: Float) {
        var stroke: GestureDescription.StrokeDescription? = null
        var releasing = false
    }

    var capture: ((Int) -> Unit)? = null
    private var active = true
    private var cfg: Cfg? = null
    private val h = Handler(Looper.getMainLooper())
    private val ptrs = LinkedHashMap<String, Ptr>()
    private val held = HashMap<Int, String>()
    private val joyDirs = HashSet<Int>()
    private var joyId: String? = null
    private var lookId: String? = null
    private var busy = false
    private var seq = 0
    private var lastX = -1f
    private var lastY = -1f
    private var btn = 0
    private val SEG = 40L
    private val lookIdle = Runnable {
        lookId?.let { release(it) }
        lookId = null
    }

    override fun onServiceConnected() {
        super.onServiceConnected()
        inst = this
        if (Build.VERSION.SDK_INT >= 34) {
            try {
                val i = serviceInfo
                if (i != null) {
                    i.setMotionEventSources(InputDevice.SOURCE_MOUSE)
                    serviceInfo = i
                }
            } catch (_: Exception) {
            }
        }
        reload()
    }

    override fun onUnbind(intent: android.content.Intent?): Boolean {
        setFloating(false)
        inst = null
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        inst = null
        super.onDestroy()
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {}
    override fun onInterrupt() {}

    fun reload() {
        val sp = getSharedPreferences("km", MODE_PRIVATE)
        active = sp.getBoolean("active", true)
        cfg = try {
            parse(JSONObject(sp.getString("cfg", "{}") ?: "{}"))
        } catch (e: Exception) {
            null
        }
        if (!active) releaseAll()
        setFloating(sp.getBoolean("float", false))
        updateFloat()
    }

    private fun pt(o: JSONObject?): Pt? =
        if (o == null) null else Pt(o.getDouble("x").toFloat(), o.getDouble("y").toFloat())

    private fun parse(j: JSONObject): Cfg {
        val keys = HashMap<Int, Pt>()
        val arr = j.optJSONArray("keys")
        if (arr != null) {
            for (i in 0 until arr.length()) {
                val k = arr.getJSONObject(i)
                keys[k.getInt("code")] = Pt(k.getDouble("x").toFloat(), k.getDouble("y").toFloat())
            }
        }
        val jo = j.optJSONObject("joy")
        val lo = j.optJSONObject("look")
        return Cfg(
            keys, pt(jo), (jo?.optDouble("r", 0.18) ?: 0.18).toFloat(),
            pt(lo), (lo?.optDouble("r", 0.2) ?: 0.2).toFloat(), (lo?.optDouble("s", 1.5) ?: 1.5).toFloat(),
            pt(j.optJSONObject("ml")), pt(j.optJSONObject("mr"))
        )
    }

    private fun metrics(): DisplayMetrics {
        val m = DisplayMetrics()
        @Suppress("DEPRECATION")
        (getSystemService(WINDOW_SERVICE) as WindowManager).defaultDisplay.getRealMetrics(m)
        return m
    }

    // ---------- Keyboard ----------
    override fun onKeyEvent(e: KeyEvent): Boolean {
        val code = e.keyCode
        val down = e.action == KeyEvent.ACTION_DOWN
        val cb = capture
        if (cb != null) {
            if (down && e.repeatCount == 0) {
                capture = null
                cb(code)
            }
            return true
        }
        if (code == KeyEvent.KEYCODE_F8) {
            if (down && e.repeatCount == 0) toggleActive()
            return true
        }
        if (!active) return false
        val c = cfg ?: return false
        val dir = when (code) {
            KeyEvent.KEYCODE_W, KeyEvent.KEYCODE_DPAD_UP -> 0
            KeyEvent.KEYCODE_S, KeyEvent.KEYCODE_DPAD_DOWN -> 1
            KeyEvent.KEYCODE_A, KeyEvent.KEYCODE_DPAD_LEFT -> 2
            KeyEvent.KEYCODE_D, KeyEvent.KEYCODE_DPAD_RIGHT -> 3
            else -> -1
        }
        if (dir >= 0 && c.joy != null) {
            if (down) joyDirs.add(dir) else joyDirs.remove(dir)
            updateJoy()
            return true
        }
        val k = c.keys[code] ?: return false
        if (down) {
            if (e.repeatCount == 0) press(code, k)
        } else {
            releaseHeld(code)
        }
        return true
    }

    private fun press(code: Int, p: Pt) {
        if (held.containsKey(code)) return
        val m = metrics()
        val x = p.x * m.widthPixels
        val y = p.y * m.heightPixels
        val id = "k${seq++}"
        held[code] = id
        touch(id, x, y, x, y)
    }

    private fun releaseHeld(code: Int) {
        held.remove(code)?.let { release(it) }
    }

    private fun updateJoy() {
        val c = cfg ?: return
        val jp = c.joy ?: return
        var dx = 0f
        var dy = 0f
        if (joyDirs.contains(0)) dy -= 1f
        if (joyDirs.contains(1)) dy += 1f
        if (joyDirs.contains(2)) dx -= 1f
        if (joyDirs.contains(3)) dx += 1f
        if (dx == 0f && dy == 0f) {
            joyId?.let { release(it) }
            joyId = null
            return
        }
        val len = Math.hypot(dx.toDouble(), dy.toDouble()).toFloat()
        val m = metrics()
        val cx = jp.x * m.widthPixels
        val cy = jp.y * m.heightPixels
        val r = c.joyR * minOf(m.widthPixels, m.heightPixels)
        var id = joyId
        if (id == null || ptrs[id] == null) {
            id = "j${seq++}"
            joyId = id
        }
        touch(id, cx, cy, cx + dx / len * r, cy + dy / len * r)
    }

    // ---------- Mouse (Android 14+) ----------
    override fun onMotionEvent(e: MotionEvent) {
        if (!active) return
        val c = cfg ?: return
        val nb = e.buttonState
        val ch = nb xor btn
        if ((ch and MotionEvent.BUTTON_PRIMARY) != 0) mouseBtn(-1, c.ml, (nb and MotionEvent.BUTTON_PRIMARY) != 0)
        if ((ch and MotionEvent.BUTTON_SECONDARY) != 0) mouseBtn(-2, c.mr, (nb and MotionEvent.BUTTON_SECONDARY) != 0)
        btn = nb
        when (e.actionMasked) {
            MotionEvent.ACTION_HOVER_MOVE, MotionEvent.ACTION_MOVE -> {
                if (lastX >= 0f) onLook(e.x - lastX, e.y - lastY)
                lastX = e.x
                lastY = e.y
            }
            MotionEvent.ACTION_HOVER_EXIT -> lastX = -1f
        }
    }

    private fun mouseBtn(code: Int, p: Pt?, down: Boolean) {
        if (p == null) return
        if (down) press(code, p) else releaseHeld(code)
    }

    private fun onLook(dx: Float, dy: Float) {
        val c = cfg ?: return
        val lp = c.look ?: return
        if (dx == 0f && dy == 0f) return
        val m = metrics()
        val cx = lp.x * m.widthPixels
        val cy = lp.y * m.heightPixels
        val rad = c.lookR * minOf(m.widthPixels, m.heightPixels)
        var id = lookId
        var p = if (id != null) ptrs[id] else null
        if (p == null || p.releasing) {
            id = "l${seq++}"
            lookId = id
            p = null
        }
        var nx = (p?.tx ?: cx) + dx * c.sens
        var ny = (p?.ty ?: cy) + dy * c.sens
        if (Math.hypot((nx - cx).toDouble(), (ny - cy).toDouble()) > rad) {
            if (p != null) p.releasing = true
            id = "l${seq++}"
            lookId = id
            nx = cx + dx * c.sens
            ny = cy + dy * c.sens
        }
        touch(id!!, cx, cy, nx, ny)
        h.removeCallbacks(lookIdle)
        h.postDelayed(lookIdle, 150)
    }

    // ---------- Floating button ----------
    private var floatView: TextView? = null

    private fun toggleActive() {
        active = !active
        getSharedPreferences("km", MODE_PRIVATE).edit().putBoolean("active", active).apply()
        if (!active) releaseAll()
        updateFloat()
        Toast.makeText(this, if (active) "المحاكي: يعمل" else "المحاكي: متوقف", Toast.LENGTH_SHORT).show()
    }

    private fun updateFloat() {
        val v = floatView ?: return
        val bg = GradientDrawable()
        bg.shape = GradientDrawable.OVAL
        bg.setColor(if (active) Color.parseColor("#CC6C5CE7") else Color.parseColor("#CC555555"))
        v.background = bg
    }

    private fun setFloating(on: Boolean) {
        val wm = getSystemService(WINDOW_SERVICE) as WindowManager
        if (!on) {
            floatView?.let { try { wm.removeView(it) } catch (_: Exception) {} }
            floatView = null
            return
        }
        if (floatView != null) return
        val v = TextView(this)
        v.text = "G"
        v.gravity = Gravity.CENTER
        v.setTextColor(Color.WHITE)
        v.textSize = 16f
        val lp = WindowManager.LayoutParams(
            130, 130,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT
        )
        lp.gravity = Gravity.TOP or Gravity.START
        lp.x = 40
        lp.y = 300
        v.setOnTouchListener(object : View.OnTouchListener {
            var sx = 0f
            var sy = 0f
            var ox = 0
            var oy = 0
            var moved = false
            override fun onTouch(view: View, e: MotionEvent): Boolean {
                when (e.action) {
                    MotionEvent.ACTION_DOWN -> { sx = e.rawX; sy = e.rawY; ox = lp.x; oy = lp.y; moved = false }
                    MotionEvent.ACTION_MOVE -> {
                        val dx = e.rawX - sx
                        val dy = e.rawY - sy
                        if (Math.abs(dx) > 12 || Math.abs(dy) > 12) moved = true
                        if (moved) {
                            lp.x = ox + dx.toInt()
                            lp.y = oy + dy.toInt()
                            wm.updateViewLayout(view, lp)
                        }
                    }
                    MotionEvent.ACTION_UP -> if (!moved) toggleActive()
                }
                return true
            }
        })
        try {
            wm.addView(v, lp)
            floatView = v
        } catch (_: Exception) {
        }
    }

    // ---------- Touch engine ----------
    private fun touch(id: String, sx: Float, sy: Float, tx: Float, ty: Float) {
        val p = ptrs[id]
        if (p == null) {
            ptrs[id] = Ptr(sx, sy, tx, ty)
        } else {
            p.tx = tx
            p.ty = ty
        }
        pump()
    }

    private fun release(id: String) {
        ptrs[id]?.releasing = true
        pump()
    }

    private fun releaseAll() {
        for (p in ptrs.values) p.releasing = true
        held.clear()
        joyDirs.clear()
        joyId = null
        lookId = null
        pump()
    }

    private fun resetAll() {
        ptrs.clear()
        held.clear()
        joyDirs.clear()
        joyId = null
        lookId = null
    }

    private fun pump() {
        if (busy || ptrs.isEmpty()) return
        val b = GestureDescription.Builder()
        val done = ArrayList<String>()
        var n = 0
        for ((id, p) in ptrs) {
            if (n >= GestureDescription.getMaxStrokeCount()) break
            val path = Path()
            path.moveTo(p.x, p.y)
            if (p.tx != p.x || p.ty != p.y) path.lineTo(p.tx, p.ty)
            val cont = !p.releasing
            val s = p.stroke
            try {
                val ns = if (s == null) GestureDescription.StrokeDescription(path, 0L, SEG, cont)
                else s.continueStroke(path, 0L, SEG, cont)
                b.addStroke(ns)
                p.stroke = ns
                p.x = p.tx
                p.y = p.ty
                n++
            } catch (e: Exception) {
                done.add(id)
                continue
            }
            if (!cont) done.add(id)
        }
        for (id in done) ptrs.remove(id)
        if (n == 0) return
        busy = true
        val ok = dispatchGesture(b.build(), object : GestureResultCallback() {
            override fun onCompleted(g: GestureDescription?) {
                busy = false
                pump()
            }

            override fun onCancelled(g: GestureDescription?) {
                busy = false
                resetAll()
            }
        }, null)
        if (!ok) {
            busy = false
            resetAll()
        }
    }
}
