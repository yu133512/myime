package com.osfans.trime.ui.main.settings

import android.os.Build
import android.os.Bundle
import android.text.InputType
import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.view.inputmethod.EditorInfo
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import androidx.appcompat.app.AlertDialog
import androidx.fragment.app.Fragment
import androidx.lifecycle.lifecycleScope
import com.osfans.trime.ai.AIAction
import com.osfans.trime.ai.AIClient
import com.osfans.trime.ai.AIError
import com.osfans.trime.ai.AIException
import com.osfans.trime.ai.AISettings
import com.osfans.trime.ai.AISettingsStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import splitties.dimensions.dp
import splitties.resources.styledColor

class AISettingsFragment : Fragment() {
    private val client get() = AIClient.shared

    private lateinit var address: EditText
    private lateinit var key: EditText
    private lateinit var model: EditText
    private lateinit var save: Button
    private lateinit var deleteKey: Button
    private lateinit var test: Button
    private lateinit var status: TextView
    private var testing: Job? = null

    override fun onCreateView(inflater: LayoutInflater, container: ViewGroup?, savedInstanceState: Bundle?): View {
        val context = requireContext()
        val column = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            val side = dp(16)
            setPadding(side, dp(8), side, dp(24))
        }

        fun note(text: String) = TextView(context).apply {
            this.text = text
            textSize = 13f
            setPadding(0, dp(8), 0, dp(8))
        }.also(column::addView)

        fun field(label: String, hint: String, type: Int) = EditText(context).apply {
            val input = View.generateViewId()
            id = input
            this.hint = hint
            inputType = type
            imeOptions = EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING
            isSaveEnabled = false
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO
            }
            column.addView(
                TextView(context).apply {
                    text = label
                    labelFor = input
                    setPadding(0, dp(12), 0, 0)
                },
            )
            column.addView(this)
        }

        val plain = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
        note("只有点击 AI 按钮时，才会把所显示的那段文字发给你填写的接口。费用和数据政策由该服务商决定。")
        address = field("API 地址", "https://…/v1", plain or InputType.TYPE_TEXT_VARIATION_URI)
        key = field("API Key", "", InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD)
        model = field("模型名", "服务商提供的模型名", plain)
        note("公网地址须使用 HTTPS。更换 API 主机并保存后，需要重新填写 Key。Key 加密保存在本机，不会备份。")

        fun button(label: String, action: () -> Unit) = Button(context).apply {
            text = label
            isAllCaps = false
            setOnClickListener { action() }
            column.addView(this)
        }
        save = button("保存", ::save)
        test = button(TEST, ::toggleTest)
        deleteKey = button("删除 Key", ::confirmDelete).apply { setTextColor(styledColor(android.R.attr.colorError)) }
        status = note("").apply {
            textSize = 15f
            accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
        }
        note("测试使用已保存的配置，只发送固定短句「${AIClient.TEST_TEXT}」。请先保存修改。")
        return ScrollView(context).apply { addView(column) }
    }

    override fun onViewCreated(view: View, savedInstanceState: Bundle?) {
        super.onViewCreated(view, savedInstanceState)
        val supported = AISettingsStore.systemMasterKey != null
        for (item in listOf(address, key, model, save, deleteKey, test)) item.isEnabled = supported
        if (supported) load(fillFields = true) else status.text = AIError.Unsupported.message
    }

    // The key can be on screen here, so keep it out of screenshots, recordings and the recent apps list.
    override fun onResume() {
        super.onResume()
        requireActivity().window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }

    override fun onPause() {
        requireActivity().window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        testing?.cancel()
        super.onPause()
    }

    private fun load(fillFields: Boolean, message: String = "") = run(message) {
        val stored = withContext(Dispatchers.IO) { client.store.status() }
        if (fillFields) {
            address.setText(stored.settings?.address.orEmpty())
            model.setText(stored.settings?.model.orEmpty())
        }
        key.hint = if (stored.hasKey) "已保存，留空则不修改" else "请输入 Key"
        deleteKey.isEnabled = stored.hasKey
        test.isEnabled = stored.hasKey
    }

    private fun save() {
        val settings = AISettings(address.text.toString(), model.text.toString())
        val newKey = key.text.toString()
        run {
            val changedHost = withContext(Dispatchers.IO) { client.store.save(settings, newKey) }
            key.text.clear()
            val message = when {
                changedHost -> "API 主机已更换。请填写新 Key 并再次保存。"
                newKey.isBlank() -> "已保存"
                else -> "Key 已保存"
            }
            load(fillFields = true, message)
        }
    }

    private fun confirmDelete() {
        AlertDialog.Builder(requireContext())
            .setMessage("删除已保存的 Key？")
            .setPositiveButton("删除") { _, _ ->
                run {
                    withContext(Dispatchers.IO) { client.store.deleteKey() }
                    load(fillFields = false, "Key 已删除")
                }
            }
            .setNegativeButton(android.R.string.cancel, null)
            .show()
    }

    private fun toggleTest() {
        testing?.let {
            it.cancel()
            return
        }
        val job = run("正在测试…") {
            client.perform(AIAction.Polish, AIClient.TEST_TEXT)
            status.text = "连接成功"
        }
        testing = job
        test.text = "取消测试"
        job.invokeOnCompletion {
            testing = null
            if (view == null) return@invokeOnCompletion
            test.text = TEST
            if (job.isCancelled) status.text = "已取消测试"
        }
    }

    private fun run(message: String = "", block: suspend () -> Unit): Job {
        status.text = message
        return viewLifecycleOwner.lifecycleScope.launch {
            try {
                block()
            } catch (failure: AIException) {
                status.text = failure.error.message
            }
        }
    }

    private companion object {
        const val TEST = "测试连接"
    }
}
