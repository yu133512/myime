package com.osfans.trime.ui.main.settings

import android.content.ClipData
import android.content.Intent
import android.graphics.Rect
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.text.InputType
import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.view.inputmethod.EditorInfo
import android.widget.ArrayAdapter
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ListView
import android.widget.ScrollView
import android.widget.TextView
import androidx.activity.result.contract.ActivityResultContracts
import androidx.appcompat.app.AlertDialog
import androidx.appcompat.widget.SwitchCompat
import androidx.core.content.FileProvider
import androidx.core.widget.doAfterTextChanged
import androidx.fragment.app.Fragment
import androidx.lifecycle.lifecycleScope
import com.osfans.trime.ai.AIAction
import com.osfans.trime.ai.AIClient
import com.osfans.trime.ai.AIConfigFile
import com.osfans.trime.ai.AIError
import com.osfans.trime.ai.AIException
import com.osfans.trime.ai.AISettings
import com.osfans.trime.ai.AISettingsStore
import com.osfans.trime.data.prefs.AppPrefs
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import splitties.dimensions.dp
import splitties.resources.styledColor
import java.io.File
import java.io.IOException

class AISettingsFragment : Fragment() {
    private val client get() = AIClient.shared

    private lateinit var address: EditText
    private lateinit var key: EditText
    private lateinit var model: EditText
    private lateinit var models: Button
    private lateinit var save: Button
    private lateinit var deleteKey: Button
    private lateinit var test: Button
    private lateinit var status: TextView
    private lateinit var refinement: SwitchCompat
    private lateinit var skipThinking: SwitchCompat
    private lateinit var share: Button
    private lateinit var import: Button
    private val refinementEnabled = AppPrefs.defaultInstance().internal.voiceAIRefinement
    private val skipThinkingEnabled = AppPrefs.defaultInstance().internal.voiceAISkipThinking
    private val requests = mutableMapOf<Button, Job>()
    private var canShareKey = false

    private val pickFile = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        uri?.let(::readConfig)
    }

    /** A shared file can hold the key, so it only stays until the user leaves this page. */
    private val shareDirectory get() = File(requireContext().cacheDir, "ai-share")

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
        note("点击 AI 按钮时，会把所显示的那段文字发给你填写的接口。费用和数据政策由该服务商决定。")
        address = field("API 地址", "https://…/v1", plain or InputType.TYPE_TEXT_VARIATION_URI)
        key = field("API Key", "", InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD)
        model = field("模型名", "点「获取模型」选择，也可以手动填写", plain)
        models = Button(context).apply {
            text = MODELS
            isAllCaps = false
            setOnClickListener { toggleModels() }
            column.addView(this)
        }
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

        fun switch(label: String, checked: Boolean, changed: (Boolean) -> Unit) = SwitchCompat(context).apply {
            text = label
            textSize = 16f
            minHeight = dp(48)
            isSaveEnabled = false
            isChecked = checked
            setOnCheckedChangeListener { _, value -> changed(value) }
            column.addView(this)
        }
        refinement = switch("说完用 AI 整理", refinementEnabled.getValue()) {
            refinementEnabled.setValue(it)
            skipThinking.isEnabled = it
        }
        note("语音输入说完后，把识别出的文字发给 AI 改错字、补标点，再写入输入框。录音不会上传。没有保存 Key 时不联网。")
        skipThinking = switch("语音整理关闭深度思考", skipThinkingEnabled.getValue()) { skipThinkingEnabled.setValue(it) }
        note("开启后整理更快，适合 DeepSeek 等会先思考再回答的模型。服务不支持时自动按普通方式整理。不影响润色、纠错、翻译和回复。")

        share = button("分享配置给别人", ::confirmShare)
        import = button("导入别人的配置") { pickFile.launch(arrayOf("*/*")) }
        note("对方也要使用 MyIME，安卓和 iPhone 通用。分享的是已保存的配置，可以选择是否包含 Key。")
        return ScrollView(context).apply { addView(column) }
    }

    override fun onViewCreated(view: View, savedInstanceState: Bundle?) {
        super.onViewCreated(view, savedInstanceState)
        if (savedInstanceState == null) shareDirectory.deleteRecursively()
        val supported = AISettingsStore.systemMasterKey != null
        for (item in listOf(address, key, model, models, save, deleteKey, test, refinement, share, import)) item.isEnabled = supported
        skipThinking.isEnabled = supported && refinement.isChecked
        if (supported) load(fillFields = true) else status.text = AIError.Unsupported.message
    }

    // The key can be on screen here, so keep it out of screenshots, recordings and the recent apps list.
    override fun onResume() {
        super.onResume()
        requireActivity().window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }

    override fun onPause() {
        requireActivity().window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        requests.values.toList().forEach { it.cancel() }
        super.onPause()
    }

    override fun onDestroyView() {
        if (!requireActivity().isChangingConfigurations) shareDirectory.deleteRecursively()
        super.onDestroyView()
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
        share.isEnabled = stored.settings != null
        canShareKey = stored.hasKey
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

    private fun confirmShare() {
        val dialog = AlertDialog.Builder(requireContext())
            .setTitle("分享 AI 配置")
            .setNegativeButton("不含 Key") { _, _ -> share(includeKey = false) }
            .setNeutralButton(android.R.string.cancel, null)
        if (canShareKey) {
            dialog.setMessage("包含 Key：对方导入就能用，费用算在你的账户上。文件没有加密，谁拿到都能用你的 Key。\n\n不含 Key：对方导入后填写自己的 Key。")
                .setPositiveButton("包含 Key") { _, _ -> share(includeKey = true) }
        } else {
            dialog.setMessage("只分享 API 地址和模型名，对方导入后填写自己的 Key。")
        }
        dialog.show()
    }

    private fun share(includeKey: Boolean) = run {
        val context = requireContext()
        val file = File(shareDirectory, AIConfigFile.NAME)
        withContext(Dispatchers.IO) {
            val data = client.store.export(includeKey).encode()
            try {
                file.parentFile?.mkdirs()
                file.writeBytes(data)
            } catch (_: IOException) {
                throw AIException(AIError.SettingsUnavailable)
            }
        }
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
        val target = Intent(Intent.ACTION_SEND).apply {
            type = "application/json"
            putExtra(Intent.EXTRA_STREAM, uri)
            clipData = ClipData.newRawUri(null, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        startActivity(Intent.createChooser(target, null))
    }

    private fun readConfig(uri: Uri) = run {
        val resolver = requireContext().contentResolver
        val file = withContext(Dispatchers.IO) {
            try {
                resolver.openInputStream(uri)?.use(AIConfigFile::read)
            } catch (_: IOException) {
                null
            } catch (_: SecurityException) {
                null
            } ?: throw AIException(AIError.InvalidConfig)
        }
        val keyNote = if (file.key == null) "文件里没有 Key。更换接口后需要填写你自己的 Key。" else "文件里包含 Key，导入后可以直接使用。"
        AlertDialog.Builder(requireContext())
            .setTitle("导入这个 AI 配置？")
            .setMessage(
                "接口：${file.address}\n模型：${file.model}\n\n$keyNote\n\n" +
                    "会替换现在的 AI 设置。以后使用 AI 和语音整理时，你的文字会发给这个接口，请确认文件来自你信任的人。",
            )
            .setPositiveButton("导入") { _, _ -> importConfig(file) }
            .setNegativeButton(android.R.string.cancel, null)
            .show()
    }

    private fun importConfig(file: AIConfigFile) = run {
        val needsKey = withContext(Dispatchers.IO) { client.store.import(file) }
        key.text.clear()
        load(fillFields = true, if (needsKey) "已导入，请填写 Key 并保存。" else "已导入")
    }

    private fun toggleTest() = toggle(test, TEST, "测试") {
        client.perform(AIAction.Polish, AIClient.TEST_TEXT)
        report("连接成功")
    }

    private fun toggleModels() = toggle(models, MODELS, "获取") {
        val names = client.models(address.text.toString(), key.text.toString())
        report("共 ${names.size} 个模型")
        chooseModel(names)
    }

    /** Runs one request from [button], which cancels it while it is running. */
    private fun toggle(button: Button, title: String, verb: String, block: suspend () -> Unit) {
        requests[button]?.let {
            it.cancel()
            return
        }
        val job = run("正在$verb…", block)
        requests[button] = job
        button.text = "取消$verb"
        job.invokeOnCompletion {
            requests.remove(button)
            if (view == null) return@invokeOnCompletion
            button.text = title
            if (job.isCancelled) status.text = "已取消$verb"
        }
    }

    private fun chooseModel(names: List<String>) {
        val context = requireContext()
        val shown = ArrayAdapter<String>(context, android.R.layout.simple_list_item_single_choice)
        val list = ListView(context).apply {
            adapter = shown
            choiceMode = ListView.CHOICE_MODE_SINGLE
        }
        fun filter(text: String) {
            shown.clear()
            shown.addAll(names.filter { it.contains(text.trim(), ignoreCase = true) })
            list.clearChoices()
            val current = shown.getPosition(model.text.toString().trim())
            if (current >= 0) {
                list.setItemChecked(current, true)
                list.setSelection(current)
            }
        }
        val content = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(16), dp(8), dp(16), 0)
            if (names.size > SEARCH_FROM) {
                addView(
                    EditText(context).apply {
                        hint = "搜索模型"
                        inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
                        imeOptions = EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING or EditorInfo.IME_ACTION_DONE
                        doAfterTextChanged { filter(it.toString()) }
                    },
                )
            }
            addView(list, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f))
        }
        filter("")
        val dialog = AlertDialog.Builder(context)
            .setTitle("选择模型")
            .setView(content)
            .setNegativeButton(android.R.string.cancel, null)
            .show()
        list.setOnItemClickListener { _, _, position, _ ->
            shown.getItem(position)?.let {
                model.setText(it)
                report("已选择 $it，点「保存」后生效。")
            }
            dialog.dismiss()
        }
    }

    /** The buttons at the bottom are far from the status line on small screens. */
    private fun report(message: String) {
        status.text = message
        if (message.isNotEmpty()) status.post { status.requestRectangleOnScreen(Rect(0, 0, status.width, status.height)) }
    }

    private fun run(message: String = "", block: suspend () -> Unit): Job {
        report(message)
        return viewLifecycleOwner.lifecycleScope.launch {
            try {
                block()
            } catch (failure: AIException) {
                report(failure.error.message)
            }
        }
    }

    private companion object {
        const val TEST = "测试连接"
        const val MODELS = "获取模型"
        const val SEARCH_FROM = 8
    }
}
