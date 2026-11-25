package harness

// Runs the real Kotlin pantry code (compiled read-only into ../harness/out, friend module so internals are visible)
// over corpus.json and writes the expected values for test/domain/pantry/pantry_parity_test.dart.
// Doubles are written as their Kotlin toString() text, so the Dart side compares them bit-exactly.

import digital.bluegrass.coquina.domain.model.*
import digital.bluegrass.coquina.domain.parse.IngredientParser
import digital.bluegrass.coquina.domain.pantry.*
import kotlinx.serialization.json.*
import java.io.File

fun q(s: String?): String {
    if (s == null) return "null"
    val b = StringBuilder("\"")
    for (c in s) {
        when {
            c == '"' -> b.append("\\\"")
            c == '\\' -> b.append("\\\\")
            c.code < 0x20 || c.code >= 0x7F -> b.append("\\u").append(String.format("%04X", c.code))
            else -> b.append(c)
        }
    }
    return b.append('"').toString()
}

fun d(v: Double?): String = if (v == null) "null" else q(v.toString())
fun arr(xs: List<String>): String = xs.joinToString(",", "[", "]")
fun b(v: Boolean): String = if (v) "1" else "0"

fun num(e: JsonElement): Double? {
    if (e is JsonNull) return null
    val p = e.jsonPrimitive
    return if (p.isString) p.content.toDouble() else p.content.toDouble()
}

fun main(args: Array<String>) {
    val corpus = Json.parseToJsonElement(File(args[0]).readText()).jsonObject
    val out = StringBuilder("{\n")

    // ---- names
    val names = LinkedHashSet<String>()
    corpus["names"]!!.jsonArray.forEach { names += it.jsonPrimitive.content }
    val lines = corpus["lines"]!!.jsonArray.map { it.jsonPrimitive.content }
    for (l in lines) { names += l; names += IngredientParser.parse(l).name }
    val nameList = names.toList()
    out.append("\"names\":[\n")
    out.append(nameList.joinToString(",\n") { s ->
        val n = PantryLogic.nameOf(s)
        arr(listOf(
            q(s), b(PantryLogic.isAssumed(s)), q(n.words.joinToString(" ")), arr(n.compounds.sorted().map { it.toString() }),
            q(PantryMatcher.tokens(s).joinToString(" ")), q(SpiceStarter.starterId(s)), q(SpiceStarter.categoryOf(s).name),
            b(PantryDraw.drains(PantryItem("x", s, PantryCategory.OTHER))),
            b(PantryDraw.drains(PantryItem("x", s, PantryCategory.PANTRY))),
        ))
    })
    out.append("],\n")

    // ---- pair matrix
    val pantryNames = corpus["pantryNames"]!!.jsonArray.map { it.jsonPrimitive.content }
    val step = maxOf(1, nameList.size / 450)
    val ingNames = nameList.filterIndexed { i, _ -> i % step == 0 }
    out.append("\"ingredientNames\":").append(arr(ingNames.map { q(it) })).append(",\n")
    out.append("\"pantryNames\":").append(arr(pantryNames.map { q(it) })).append(",\n")
    out.append("\"matches\":[\n")
    out.append(pantryNames.joinToString(",\n") { p -> q(ingNames.joinToString("") { i -> b(PantryLogic.matches(p, i)) }) })
    out.append("],\n")
    // Every pair is scored; only the non-null scores are written ([pantry index, ingredient index, score]).
    val scored = ArrayList<String>()
    pantryNames.forEachIndexed { pi, p -> ingNames.forEachIndexed { ii, i -> PantryMatcher.score(p, i)?.let { scored += "[$pi,$ii,$it]" } } }
    out.append("\"scores\":[\n").append(scored.joinToString(",\n")).append("],\n")

    // ---- pantries
    val pantries = corpus["pantries"]!!.jsonArray.map { pa ->
        pa.jsonArray.map { e ->
            val o = e.jsonObject
            val level = PantryLevel.valueOf(o["level"]!!.jsonPrimitive.content)
            PantryItem(
                id = o["id"]!!.jsonPrimitive.content, name = o["name"]!!.jsonPrimitive.content,
                category = PantryCategory.valueOf(o["category"]!!.jsonPrimitive.content), level = level,
                usesSinceRestock = o["uses"]!!.jsonPrimitive.int, fraction = num(o["fraction"]!!) ?: level.topFraction,
            )
        }
    }
    fun idx(pantry: List<PantryItem>, x: PantryItem?): String = if (x == null) "null" else pantry.indexOfFirst { it === x }.toString()
    out.append("\"pantryRows\":[\n")
    out.append(pantries.joinToString(",\n") { pantry ->
        val index = PantryIndex(pantry)
        val rows = ingNames.map { n ->
            arr(listOf(
                q(index.mark(n).name), arr(index.matching(n).map { idx(pantry, it) }), idx(pantry, PantryMatcher.bestFor(n, pantry)),
                arr(PantryMatcher.itemsFor(n, pantry).map { idx(pantry, it) }),
            ))
        }
        "{\"rows\":" + arr(rows) + ",\"comparisons\":" + index.comparisons +
            ",\"probablyLow\":" + arr(PantryLogic.probablyLow(pantry).map { idx(pantry, it) }) +
            ",\"drains\":" + q(pantry.joinToString("") { b(PantryDraw.drains(it)) }) +
            ",\"toStrings\":" + arr(pantry.map { q(it.toString()) }) + "}"
    })
    out.append("],\n")

    // ---- amounts
    val items = corpus["items"]!!.jsonArray.map { e ->
        val a = e.jsonArray
        val name = a[0].jsonPrimitive.content
        PantryItem(name.lowercase(), name, PantryCategory.valueOf(a[1].jsonPrimitive.content))
    }
    val hand = corpus["hand"]!!.jsonArray.map { e ->
        val a = e.jsonArray
        val min = num(a[1])
        Ingredient(
            raw = a[0].jsonPrimitive.content,
            amount = if (min == null) null else Amount(min, num(a[2])),
            unit = (a[3] as? JsonPrimitive)?.contentOrNull?.let { MeasureUnit.valueOf(it) },
            unitText = (a[4] as? JsonPrimitive)?.contentOrNull,
            name = a[5].jsonPrimitive.content,
        )
    }
    val factors = corpus["factors"]!!.jsonArray.map { num(it)!! }
    val parsed = lines.map { IngredientParser.parse(it) }
    out.append("\"amounts\":[\n")
    out.append((parsed + hand).joinToString(",\n") { ing ->
        arr(listOf(
            d(PantryDraw.teaspoons(ing, 1.0, PantryDrawRates.DEFAULT)),
            arr(items.map { d(PantryDraw.amountFor(it, ing)) }),
            q(items.joinToString("") { b(PantryDraw.isFreshFor(it, ing)) }),
        ))
    })
    out.append("],\n")
    out.append("\"handFactors\":[\n")
    out.append(hand.joinToString(",\n") { ing ->
        arr(factors.map { f -> arr(listOf(d(PantryDraw.teaspoons(ing, f, PantryDrawRates.DEFAULT))) + items.map { d(PantryDraw.amountFor(it, ing, f)) }) })
    })
    out.append("],\n")

    // ---- draws
    fun rates(name: String?): PantryDrawRates = when (name) {
        null -> PantryDrawRates.DEFAULT
        "fast" -> PantryDrawRates(spicePerTsp = 0.2, staplePerTsp = 0.05)
        "cats" -> PantryDrawRates(drainedCategories = setOf(PantryCategory.FRIDGE, PantryCategory.BAKING))
        "cap" -> PantryDrawRates(capPerMake = 0.9, minKnown = 0.0, minUnknown = 0.5)
        else -> error(name)
    }
    out.append("\"draws\":[\n")
    out.append(corpus["draws"]!!.jsonArray.joinToString(",\n") { e ->
        val o = e.jsonObject
        val recipe = Recipe("r", "R", ingredients = o["lines"]!!.jsonArray.map { IngredientParser.parse(it.jsonPrimitive.content) })
        val pantry = pantries[o["pantry"]!!.jsonPrimitive.int]
        val f = num(o["factor"]!!)!!
        val r = rates((o["rates"] as? JsonPrimitive)?.contentOrNull)
        val uses = PantryDraw.draw(recipe, pantry, 1700000000123L, f, r)
        "{\"uses\":" + arr(uses.map { q(it.toString()) }) + ",\"flags\":" + q(uses.joinToString("") { b(it.drained) + b(it.nowOut) }) +
            ",\"drawDown\":" + arr(PantryLogic.drawDown(recipe, pantry, 42L, f).map { q(it.toString()) }) + "}"
    })
    out.append("],\n")

    // ---- canMake
    out.append("\"canMake\":[\n")
    out.append(corpus["canMake"]!!.jsonArray.joinToString(",\n") { e ->
        val o = e.jsonObject
        val recipes = o["recipes"]!!.jsonArray.mapIndexed { j, ls ->
            Recipe("r$j", "R$j", ingredients = ls.jsonArray.map { IngredientParser.parse(it.jsonPrimitive.content) })
        }
        val pantry = pantries[o["pantry"]!!.jsonPrimitive.int]
        val allow = o["allow"]!!.jsonPrimitive.int
        arr(PantryLogic.canMake(recipes, pantry, allow).map { q(it.id) })
    })
    out.append("],\n")

    // ---- toStrings and starter lists
    out.append("\"rates\":").append(arr(listOf(null, "fast", "cats", "cap").map { q(rates(it).toString()) })).append(",\n")
    out.append("\"rack\":").append(arr(SpiceStarter.rackSections.map { q(it.toString()) })).append(",\n")
    out.append("\"extras\":").append(arr(SpiceStarter.rackSections.map { s -> arr(s.extras.map { q(it) }) })).append(",\n")
    out.append("\"allNames\":").append(arr(SpiceStarter.allNames.map { q(it) })).append(",\n")
    out.append("\"preselected\":").append(arr(SpiceStarter.preselected.map { q(it) })).append(",\n")
    fun c(code: Int): String = Char(code).toString()
    val probes = listOf(
        "Paprika", "paprika ", "PEPPER", "pepper", " Chili ", "chili", "Chilli", "Basil", "",
        "Ch" + c(0x131) + "l" + c(0x131), "PAPR" + c(0x130) + "KA", "Papr" + c(0x131) + "ka", "Papri" + c(0x212A) + "a",
        listOf(0xFF30, 0xFF25, 0xFF30, 0xFF30, 0xFF25, 0xFF32).joinToString("") { c(it) },
        "Pepper" + c(0xA0), c(0xA0) + "Pepper", "Pepper" + c(0x85), c(9) + "Pepper" + c(10), "pepper" + c(0x17F),
    )
    out.append("\"variants\":").append(arr(probes.map { p -> arr(listOf(q(p), arr(SpiceStarter.variantsOf(p).map { q(it) }))) })).append(",\n")
    val starterNames = nameList.take(400)
    out.append("\"toPantryItems\":").append(arr(SpiceStarter.toPantryItems(starterNames, 77L).map { q(it.toString()) })).append("\n")

    out.append("}\n")
    File(args[1]).writeText(out.toString(), Charsets.UTF_8)
    println("names ${nameList.size}, ingredientNames ${ingNames.size}, pantries ${pantries.map { it.size }}")
}
