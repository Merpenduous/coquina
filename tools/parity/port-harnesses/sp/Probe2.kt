package probe2

import digital.bluegrass.coquina.domain.model.*
import digital.bluegrass.coquina.domain.plan.*
import digital.bluegrass.coquina.domain.search.*
import kotlin.random.Random

fun lit(s: String): String = buildString {
    append('\'')
    for (ch in s) {
        when {
            ch == '\'' -> append("\\'")
            ch == '\\' -> append("\\\\")
            ch == '$' -> append("\\$")
            ch.code < 0x20 || ch.code >= 0x7F -> append("\\u" + "%04X".format(ch.code))
            else -> append(ch)
        }
    }
    append('\'')
}

val folds = listOf(
    "Crème Brûlée Soup", "Straße-Œuf", "İstanbul", "jalapeño", "sauté", "ÆØÅ æøå", "Łódź", "Đorđe", "ıi", "ﬁsh", "ẞ",
    "Ǆ", "ǅ", "Ω", "ΆΣ ΟΔΟΣ", "Ⅻ", "½", "٣", "１２３", "Ｃａｆé", "🍲 soup", "𝐀bc", "á", "e⃝", "ñ",
    " nbsp thin", "tab\tnew\nline", "rock 'n' roll", "don`t", "itʼs", "a‘b’c", "C++ & C#",
    "  lead trail  ", "---", "", "Ǳ", "ŉ", "Ȃ", "Ⓐ", "Ꭰ", "Ა", "ǰ", "Å", "K", "ﬀ", "ǈ", "Ϊ́", "Phở",
    "Tiếng Việt", "한국어", "がぎ", "नमस्ते", "ภาษาไทย", "مَرْحَبًا", "שָׁלוֹם", "ʼ", "Ŀ", "Ø̈", "Йогурт", "Ёлка", "Ğ",
    "ð", "Þ", "ŋ", "\uD800x", "x\uDC00", "ABC def", "Grandma's favourite", "1/2 cup", "100% Whole-Wheat",
    "Mac 'n' Cheese", "PIÑA COLADA", "Ñandú", "Crêpes Suzette", "Smörgåsbord", "Œufs à la neige", "Ærøskøbing",
    "Bánh mì", "Käsespätzle", "\u0000\u0007bell", "a\u0085b", "a﻿b", "a​b", "a­b", "à́",
    "́lead", "ǅungla", "ĲSSEL", "Ꝺ", "Ⴀ", "ǉ", "ẞß", "ΐ", "ﬃ", "Ꮳ", "ꭰ",
)

fun main() {
    for (s in folds) println("  (${lit(s)}, ${lit(SearchText.fold(s))}),")
    println("WORDS " + SearchText.words("  Crème brûlée, CRÈME   brulee!! ") + SearchText.words("") + SearchText.words("Grandma's   'best'"))
    val q = RecipeSearchQuery(" Crème  BRULEE crème ").toggle(SearchField.NAME).toggle(SearchField.INGREDIENTS)
        .toggle(RecipeFilter.Under30).toggle(RecipeFilter.Tag("Winter")).toggle(RecipeFilter.ByCourse(Course.LUNCH)).toggle(RecipeFilter.Favorites)
    println("KEY " + q.listKey)
    println("STR " + q)
    println("OFF " + q.toggle(RecipeFilter.Under30).toggle(SearchField.NAME))
    println("EMPTYKEY " + RecipeSearchQuery().listKey)

    val finder = RecipeFinder(RecipeSearchIndex())
    fun r(id: String, tags: List<String>) = Recipe(id = id, title = "T $id", tags = tags)
    val tagBox = listOf(
        r("1", listOf("Winter", " winter ", "Soup")), r("2", listOf("soup", "Quick")), r("3", listOf("Quick", "Zesty", "apple")),
        r("4", listOf("Banana", "cherry", "Date", "quick")), r("5", listOf("", "  ", "Eel")),
    )
    val res = finder.find(tagBox, RecipeSearchQuery(filters = setOf(RecipeFilter.Tag("winter"), RecipeFilter.Tag("Fig"), RecipeFilter.Tag("Quick"))))
    println("CHIPS " + res.chips.map { "${it.label}:${it.selected}" })
    println("COURSECHIPS " + res.courseChips)
    println("VISIBLE " + res.visible.map { it.id })
    println("NULL " + finder.find(null, RecipeSearchQuery()).all + " " + finder.find(null, RecipeSearchQuery()).chips.size)

    // WeekFill, exactly as WeekFillTest builds its drafts (Random(1)).
    val day = 86_400_000L
    val now = 1_000 * day
    fun rr(id: String, fav: Boolean = false, rating: Int? = null, cooked: Int = 0, title: String = "Title $id", courses: List<Course> = emptyList(), tags: List<String> = emptyList()) =
        Recipe(id = id, title = title, favorite = fav, rating = rating, cookedCount = cooked, courses = courses, tags = tags)
    fun e(d: Long, slot: MealSlot?, recipe: String? = null, kind: PlanKind = PlanKind.RECIPE) = PlanEntry("e$d$slot", d, kind, "Entry $recipe", recipeId = recipe, course = slot)
    fun draft(style: FillStyle, box: List<Recipe>, nights: List<Long> = (0L..6L).toList(), week: List<PlanEntry> = emptyList(), last: Map<String, Long> = emptyMap(), seed: Int = 1) =
        WeekFill.draft(style, nights, box, week, last, now, Random(seed))
    fun show(name: String, d: WeekDraft) = println("DRAFT $name picks=${d.picks.map { "${it.epochDay}:${it.recipe.id}" }} spare=${d.spare.map { it.id }} open=${d.openNights} short=${d.short}")

    show("favorites", draft(FillStyle.RECENT_FAVORITES, listOf(rr("heart", fav = true), rr("four", rating = 4), rr("three", rating = 3), rr("lately", cooked = 1), rr("long", cooked = 5), rr("plain")),
        last = mapOf("lately" to now - 10 * day, "long" to now - 61 * day)))
    show("somethingNew", draft(FillStyle.SOMETHING_NEW, listOf(rr("recent", cooked = 1), rr("old", cooked = 2), rr("otherPhone", cooked = 1), rr("n1"), rr("n2")),
        last = mapOf("recent" to now - day, "old" to now - 90 * day)))
    show("neverRepeats", draft(FillStyle.RECENT_FAVORITES, List(5) { rr("a$it", fav = true) } + rr("copy", fav = true, title = "TITLE  a1") + rr("planned", fav = true),
        week = listOf(e(0, MealSlot.LUNCH, "planned"))))
    val d = draft(FillStyle.SOMETHING_NEW, List(4) { rr("a$it") }, nights = listOf(1, 2, 3))
    show("swapBase", d)
    show("swapped", d.swap(2))
    var x = d
    repeat(9) { x = x.swap(1L + it % 3) }
    show("swap9", x)
    show("removed", d.remove(2))
    show("nothing", draft(FillStyle.RECENT_FAVORITES, listOf(rr("plain"))))
    show("knownDinners", draft(FillStyle.SOMETHING_NEW, List(30) { rr("plain$it") } + rr("d1", courses = listOf(Course.DINNER)) + rr("d2", tags = listOf("Dinner")) +
        rr("cooked", cooked = 1, courses = listOf(Course.DINNER))))
    // Wider shuffles.
    for (seed in listOf(42, 0, -1, 123456789, Int.MIN_VALUE)) {
        show("fav20/$seed", draft(FillStyle.RECENT_FAVORITES, List(20) { rr("f$it", fav = true) }, seed = seed))
        show("new20/$seed", draft(FillStyle.SOMETHING_NEW, List(20) { rr("n$it", tags = if (it % 3 == 0) listOf("Supper") else emptyList()) } + List(4) { rr("c$it", cooked = it + 1) },
            last = mapOf("c0" to 5L, "c2" to 3L), seed = seed))
    }
    println("OPEN " + WeekFill.openNights(10, 11, listOf(e(11, MealSlot.DINNER, "a"), e(12, MealSlot.LUNCH, "b"), e(13, MealSlot.DINNER, kind = PlanKind.NOTE), e(14, null, "c"))))
    println("TOSTRING " + d.copy(picks = d.picks.take(1)).let { it.copy(picks = it.picks.map { p -> p.copy(recipe = Recipe(id = p.recipe.id, title = "T")) }, spare = emptyList()) })
    for (t in listOf("Ice Cream Sandwich", "Pie Crust Pizza", "Pickled Herring with Rice", "Sweet Rolls", "Roast and Gravy", "Shepherd's Pie", "Banana Bread Pudding",
        "Pickled", "Ice", "crust", "Chocolate Ice  Cream!", "Crème Brûlée", "Pot Roast", "Sloppy Joes", "Dinner Rolls", "Main Rolls")) {
        println("ISDINNER title=${lit(t)} ${WeekFill.isDinner(rr("a", title = t))}")
    }
    for (t in listOf("Main course", "Entrées", "Side Dish", "ice-cream", "Ice Cream Cake", "SUPPER CLUB", "Dessért", "Drinks & More", "Holiday")) {
        println("ISDINNER tag=${lit(t)} ${WeekFill.isDinner(rr("a", tags = listOf(t)))}")
    }
}
