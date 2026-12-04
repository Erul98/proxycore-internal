package com.company.proxycore.ui

import android.app.Activity
import android.app.AlertDialog
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.os.Handler
import android.os.Looper
import android.text.InputType
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.ArrayAdapter
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ListView
import android.widget.TextView
import com.company.proxycore.ProxyCore
import com.company.proxycore.TrafficFlow
import kotlin.math.abs

/**
 * Edge-snapping floating debug pill displaying request count + red 4xx/5xx error badge,
 * auto-dimming to alpha = 0.5f after 3 seconds idle, and opening a Quick Inspector sheet on tap.
 */
internal class FloatingBubble {
    private val mainHandler = Handler(Looper.getMainLooper())
    private var containerView: LinearLayout? = null
    private var countLabel: TextView? = null
    private var errorBadge: TextView? = null
    private var dimRunnable: Runnable? = null

    private val flowListener: (List<TrafficFlow>) -> Unit = { flows ->
        mainHandler.post { updateCounts(flows) }
    }

    fun attach(activity: Activity) {
        mainHandler.post {
            val decor = activity.window?.decorView as? ViewGroup ?: return@post
            if (containerView != null && containerView?.parent === decor) {
                updateCounts(ProxyCore.getCapturedFlows())
                return@post
            }
            detachInternal()

            val dm = activity.resources.displayMetrics
            val padH = (10 * dm.density).toInt()
            val padV = (6 * dm.density).toInt()

            val pill = LinearLayout(activity).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(padH, padV, padH, padV)
                elevation = 16f * dm.density
                alpha = 1.0f
                background = GradientDrawable().apply {
                    shape = GradientDrawable.RECTANGLE
                    cornerRadius = 999f * dm.density
                    setColor(Color.parseColor("#004A77"))
                    setStroke((1.5f * dm.density).toInt(), Color.parseColor("#A8C7FA"))
                }
            }

            val reqText = TextView(activity).apply {
                textSize = 11f
                setTextColor(Color.parseColor("#C2E7FF"))
            }

            val errText = TextView(activity).apply {
                textSize = 10f
                setTextColor(Color.WHITE)
                gravity = Gravity.CENTER
                val errPadH = (6 * dm.density).toInt()
                val errPadV = (1 * dm.density).toInt()
                setPadding(errPadH, errPadV, errPadH, errPadV)
                background = GradientDrawable().apply {
                    shape = GradientDrawable.RECTANGLE
                    cornerRadius = 999f * dm.density
                    setColor(Color.parseColor("#EF4444"))
                }
                visibility = View.GONE
            }

            val errParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            ).apply {
                leftMargin = (6 * dm.density).toInt()
            }

            pill.addView(reqText)
            pill.addView(errText, errParams)

            val params = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            ).apply {
                leftMargin = dm.widthPixels - (110 * dm.density).toInt()
                topMargin = (dm.heightPixels * 0.45f).toInt()
            }

            var downRawX = 0f
            var downRawY = 0f
            var startLeft = 0
            var startTop = 0
            var isDrag = false

            pill.setOnTouchListener { v, event ->
                val lp = v.layoutParams as FrameLayout.LayoutParams
                val width = v.width.takeIf { it > 0 } ?: (96 * dm.density).toInt()
                val height = v.height.takeIf { it > 0 } ?: (36 * dm.density).toInt()
                when (event.actionMasked) {
                    MotionEvent.ACTION_DOWN -> {
                        cancelDim()
                        v.alpha = 1.0f
                        downRawX = event.rawX
                        downRawY = event.rawY
                        startLeft = lp.leftMargin
                        startTop = lp.topMargin
                        isDrag = false
                        true
                    }
                    MotionEvent.ACTION_MOVE -> {
                        val dx = (event.rawX - downRawX).toInt()
                        val dy = (event.rawY - downRawY).toInt()
                        if (abs(dx) > 8 || abs(dy) > 8) {
                            isDrag = true
                        }
                        lp.leftMargin = (startLeft + dx).coerceIn(0, (dm.widthPixels - width).coerceAtLeast(0))
                        lp.topMargin = (startTop + dy).coerceIn(0, (dm.heightPixels - height).coerceAtLeast(0))
                        v.layoutParams = lp
                        true
                    }
                    MotionEvent.ACTION_UP -> {
                        val snapLeft = if (lp.leftMargin + width / 2 < dm.widthPixels / 2) {
                            (10 * dm.density).toInt()
                        } else {
                            (dm.widthPixels - width - (10 * dm.density).toInt()).coerceAtLeast(0)
                        }
                        lp.leftMargin = snapLeft
                        v.layoutParams = lp
                        scheduleDim(v)

                        if (!isDrag) {
                            showQuickInspector(activity)
                        }
                        true
                    }
                    else -> false
                }
            }

            decor.addView(pill, params)
            containerView = pill
            countLabel = reqText
            errorBadge = errText
            ProxyCore.addFlowListener(flowListener)
            scheduleDim(pill)
        }
    }

    fun detach(activity: Activity) {
        mainHandler.post {
            val decor = activity.window?.decorView as? ViewGroup
            if (decor != null && containerView?.parent === decor) {
                detachInternal()
            }
        }
    }

    private fun detachInternal() {
        cancelDim()
        ProxyCore.removeFlowListener(flowListener)
        (containerView?.parent as? ViewGroup)?.removeView(containerView)
        containerView = null
        countLabel = null
        errorBadge = null
    }

    private fun updateCounts(flows: List<TrafficFlow>) {
        countLabel?.text = "${flows.size} req"
        val errCount = flows.count { it.status == 0 || it.status >= 400 }
        errorBadge?.apply {
            if (errCount > 0) {
                text = errCount.toString()
                visibility = View.VISIBLE
            } else {
                visibility = View.GONE
            }
        }
    }

    private fun scheduleDim(view: View) {
        cancelDim()
        val r = Runnable { view.animate().alpha(0.5f).setDuration(250).start() }
        dimRunnable = r
        mainHandler.postDelayed(r, 3000L)
    }

    private fun cancelDim() {
        dimRunnable?.let { mainHandler.removeCallbacks(it) }
        dimRunnable = null
    }

    private fun showQuickInspector(activity: Activity) {
        val flows = ProxyCore.getCapturedFlows().asReversed()
        val container = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            val pad = (16 * activity.resources.displayMetrics.density).toInt()
            setPadding(pad, pad, pad, pad)
        }

        val statusText = TextView(activity).apply {
            text = "Hub: ${ProxyCore.connectionStatus()}\nCaptured: ${flows.size} requests"
            textSize = 12f
        }
        container.addView(statusText)

        val urlInput = EditText(activity).apply {
            hint = "Pairing URL from ProxyCore Desktop (ws://…?pk=…)"
            inputType = InputType.TYPE_TEXT_VARIATION_URI
            textSize = 12f
        }
        container.addView(urlInput)

        val labels = flows.map { f ->
            val mockTag = if (f.isMocked) " [MOCK]" else ""
            "[${f.status}] ${f.method} ${f.host}${f.path} (${f.durationMs}ms)$mockTag"
        }

        val listView = ListView(activity).apply {
            adapter = ArrayAdapter(activity, android.R.layout.simple_list_item_1, labels)
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                (320 * activity.resources.displayMetrics.density).toInt()
            )
        }

        listView.setOnItemClickListener { _, _, position, _ ->
            showFlowDetail(activity, flows[position])
        }
        container.addView(listView)

        val dialog = AlertDialog.Builder(activity)
            .setTitle("ProxyCore Quick Inspector")
            .setView(container)
            .setPositiveButton("Connect URL") { _, _ ->
                val manual = urlInput.text?.toString().orEmpty()
                if (manual.isNotBlank()) {
                    ProxyCore.connectManually(manual)
                }
            }
            .setNeutralButton("Clear") { _, _ ->
                ProxyCore.clearCapturedFlows()
            }
            .setNegativeButton("Close", null)
            .create()

        dialog.window?.setGravity(Gravity.BOTTOM)
        dialog.show()
    }

    private fun showFlowDetail(activity: Activity, flow: TrafficFlow) {
        val details = buildString {
            appendLine("${flow.method} ${flow.url}")
            appendLine("Status: ${flow.status} (${flow.durationMs}ms)")
            appendLine()
            appendLine("--- Response Body (${flow.response.sizeBytes} B) ---")
            appendLine(flow.response.body.ifEmpty { "(empty)" })
            appendLine()
            appendLine("--- Request Body (${flow.request.sizeBytes} B) ---")
            appendLine(flow.request.body.ifEmpty { "(empty)" })
        }

        AlertDialog.Builder(activity)
            .setTitle("${flow.method} ${flow.path}")
            .setMessage(details)
            .setPositiveButton("Send to Desktop") { _, _ ->
                ProxyCore.sendFlowToDesktop(flow)
            }
            .setNegativeButton("Back", null)
            .show()
    }
}
