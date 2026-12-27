package com.osfans.trime.ime.bar.ui

import android.content.Context
import android.util.TypedValue
import android.view.Gravity
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.TextView
import com.osfans.trime.R
import com.osfans.trime.data.theme.ThemeScope
import com.osfans.trime.util.rippleDrawable
import splitties.dimensions.dp
import splitties.views.dsl.core.Ui

/** A scrolling row of words that usually follow what was just typed. */
class AssociationUi(
    override val ctx: Context,
    private val scope: ThemeScope,
) : Ui {
    var onSelect: ((String) -> Unit)? = null

    private val words = LinearLayout(ctx).apply { gravity = Gravity.CENTER_VERTICAL }

    private val scroller = HorizontalScrollView(ctx).apply {
        isHorizontalScrollBarEnabled = false
        overScrollMode = HorizontalScrollView.OVER_SCROLL_NEVER
        addView(words, LinearLayout.LayoutParams(WRAP_CONTENT, MATCH_PARENT))
    }

    val dismiss = ToolButton(ctx, R.drawable.ic_outline_cancel_24, scope).apply {
        contentDescription = "关闭联想"
    }

    override val root = LinearLayout(ctx).apply {
        addView(scroller, LinearLayout.LayoutParams(0, MATCH_PARENT, 1f))
        addView(dismiss, LinearLayout.LayoutParams(ctx.dp(40), MATCH_PARENT))
    }

    fun show(suggestions: List<String>) {
        while (words.childCount > suggestions.size) words.removeViewAt(words.childCount - 1)
        while (words.childCount < suggestions.size) words.addView(word(), LinearLayout.LayoutParams(WRAP_CONTENT, MATCH_PARENT))
        suggestions.forEachIndexed { index, suggestion -> (words.getChildAt(index) as TextView).text = suggestion }
        scroller.scrollTo(0, 0)
    }

    private fun word() = TextView(ctx).apply {
        gravity = Gravity.CENTER
        maxLines = 1
        minWidth = ctx.dp(40)
        setPadding(ctx.dp(10), 0, ctx.dp(10), 0)
        setTextSize(TypedValue.COMPLEX_UNIT_SP, scope.theme.style.candidateTextSize)
        typeface = scope.theme.fonts.candidate
        applyColors()
        setOnClickListener { onSelect?.invoke(text.toString()) }
    }

    private fun TextView.applyColors() {
        setTextColor(scope.colors.candidateTextColor)
        background = rippleDrawable(scope.colors.hilitedCandidateBackColor)
    }

    fun refreshColors() {
        for (index in 0 until words.childCount) (words.getChildAt(index) as TextView).applyColors()
        dismiss.refreshColors()
    }
}
