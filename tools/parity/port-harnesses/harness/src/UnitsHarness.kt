package digital.bluegrass.coquina.domain.units

import digital.bluegrass.coquina.domain.model.Amount
import digital.bluegrass.coquina.domain.model.Ingredient
import digital.bluegrass.coquina.domain.model.MeasureUnit
import digital.bluegrass.coquina.domain.model.UnitSystem
import digital.bluegrass.coquina.domain.parse.IngredientParser
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import java.io.File
import kotlin.random.Random

private fun d(v: Double?): JsonElement = if (v == null) JsonNull else JsonPrimitive(v.toString())
private fun s(v: String?): JsonElement = if (v == null) JsonNull else JsonPrimitive(v)
private fun row(vararg xs: JsonElement) = JsonArray(xs.toList())
private inline fun guard(block: () -> String): String = try { block() } catch (e: Exception) { "!" }

private fun fractionValues(full: Boolean): List<Double> {
    val vs = mutableListOf<Double>()
    val step = if (full) 1000 else 20
    for (i in 0..12 * step) vs += i.toDouble() / step
    val step2 = if (full) 100 else 2
    for (i in 12 * step2..40 * step2) vs += i.toDouble() / step2
    for (k in 1..(if (full) 400 else 16)) { vs += k / 8.0; vs += k / 3.0; vs += k / 16.0; vs += k / 6.0 }
    vs += listOf(
        0.0, -0.0, 1e-9, 1e-4, 0.001, 0.004, 0.005, 0.0049, 0.0051, 0.015, 0.0625, 1.005, 2.675, 1.115, 0.145, 0.285,
        4.2299, 0.6667, 1.333, 2.02, 2.98, 9.99, 9.999, 10.0, 10.24, 10.25, 10.75, 19.75, 19.99, 19.999, 20.0, 20.5,
        21.5, 99.5, 1e6, 1e7, 1.5e7, 1e15, 9.2e18, 9.3e18, 1e19, 1e300, Double.MAX_VALUE, Double.MIN_VALUE, Double.NaN,
        Double.POSITIVE_INFINITY, Double.NEGATIVE_INFINITY, -0.5, -1.333, -0.001, -12.5, -20.5, -2.5, -10.25, -1e19,
        1.0 / 3, 2.0 / 3, 1.0 / 6, 5.0 / 6, 0.115, 0.135, 0.165, 0.2, 0.4, 0.6, 0.8, 0.95, 0.96, 0.97, 0.985, 0.99,
        1.04, 1.05, 1.06, 0.03, 0.04, 0.11, 0.14, 0.36, 0.39, 0.46, 0.54, 0.61, 0.64, 0.69, 0.72, 0.78, 0.86, 0.89,
        0.105, 0.0999, 0.995, 0.994, 0.996, 3.14159, 2.71828, 1.4999, 1.5001, 7.875, 7.88, 9.875, 9.9, 9.95, 9.96,
    )
    val r = Random(7)
    repeat(if (full) 20000 else 100) { vs += r.nextDouble() * 25 }
    repeat(if (full) 2000 else 20) { vs += -r.nextDouble() * 25 }
    repeat(if (full) 2000 else 20) { vs += r.nextDouble() * 1e6 }
    repeat(if (full) 2000 else 20) { vs += r.nextDouble() * 0.05 }
    return vs.distinctBy { it.toRawBits() }
}

private fun parseTexts(full: Boolean): List<String> {
    val parts = if (full) listOf(
        "1", "12", "0", "007", "1/2", "3/4", "5/4", "½", "⅓", "⅕", ".5", "1.5", "1.", "-1", "+2", "a", "", "1-1/2",
        "١", "３", "1/0", "0/0", "1/2/3", "9223372036854775807", "9223372036854775808", "-9223372036854775808", "1e3",
        "NaN", "⅞⅞",
    ) else listOf("1", "12", "1/2", "5/4", "½", "⅕", ".5", "1.5", "-1", "a", "", "١")
    val seps = if (full) listOf(" ", "", "-", " - ", "\t", " ", "  ", " to ", "/", "⁄")
    else listOf(" ", "", "-", " - ", " ")
    val out = mutableListOf<String>()
    for (a in parts) for (sep in seps) for (b in parts) out += a + sep + b
    out += listOf(
        "1 1/2", "1½", "1 ½", "½", "1.5", "3/4", "1-1/2", ".5", " 12 ", "", "abc", "1/0", "NaN", "1 2 3", "2 3",
        "1⁄2", "1 1⁄2", "1 3/2", "1 ⅕", "1⅕", "1 - 1/2", "1 -1/2", "1- 1/2", "1\t-\t1/2", "+1/2", "-1/2", "1/-2",
        "١/٢", "１/２", "１ １/２", "1/2/3", "1.", "1.2.3", "9223372036854775807/1", "9223372036854775808/1",
        "-9223372036854775808/2", "0x10", " 3 ", "3 ", " 3", "1 1/2", "1 1/2", " 3 ",
        "1e3", "Infinity", "1,5", "½½", "1 ½ ", "00012", "0/5", "2 1½", "1 1 /2", "1 1/ 2", "1/2 1", "-", "/", "1/",
        "/2", " / ", "1 .5", "1.5 1/2", "1 0.5", "1 ½.", "12½", "12-3/4", "1--1/2", "1 - - 1/2", "1\u000B1/2",
        "1\u000C1/2", "1\r\n1/2", "1\u00851/2", "1 1/2", "1﻿1/2", "٣ ½", "3 ٣/٤", "0.000000000000000000001",
        "99999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999" +
            "999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999" +
            "999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999" +
            "999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999",
    )
    return out.distinct()
}

private val unitNames = listOf(
    "tsp", "tsps", "teaspoon", "teaspoons", "tspn", "tbsp", "tbsps", "tbs", "tbl", "tbls", "tblsp", "tablespoon",
    "tablespoons", "cup", "cups", "c", "fl oz", "floz", "fl ozs", "fluid ounce", "fluid ounces", "fl ounce",
    "fl ounces", "pt", "pts", "pint", "pints", "qt", "qts", "quart", "quarts", "gal", "gals", "gallon", "gallons",
    "ml", "mls", "milliliter", "milliliters", "millilitre", "millilitres", "l", "liter", "liters", "litre", "litres",
    "lt", "oz", "ozs", "ounce", "ounces", "lb", "lbs", "pound", "pounds", "g", "gr", "gram", "grams", "gramme",
    "grammes", "kg", "kgs", "kilogram", "kilograms", "kilo", "kilos", "in", "inch", "inches", "cm", "cms",
    "centimeter", "centimeters", "centimetre", "centimetres",
)

private val freeWords = listOf(
    "clove", "cloves", "can", "cans", "jar", "jars", "package", "packages", "pkg", "pkgs", "bunch", "bunches", "sprig",
    "sprigs", "pinch", "pinches", "dash", "dashes", "slice", "slices", "stick", "sticks", "head", "heads", "stalk",
    "stalks", "handful", "handfuls", "piece", "pieces", "box", "boxes", "bag", "bags", "bottle", "bottles", "container",
    "containers", "packet", "packets", "envelope", "envelopes", "loaf", "loaves", "sheet", "sheets", "strip", "strips",
    "fillet", "fillets", "drop", "drops", "splash", "splashes", "knob", "knobs", "cube", "cubes", "ear", "ears", "rib",
    "ribs", "tin", "tins", "carton", "cartons",
)

private fun unitTokens(full: Boolean): List<String> {
    val variants: List<(String) -> String> = listOf(
        { it }, { it.uppercase() }, { it.replaceFirstChar { c -> c.uppercaseChar() } }, { "$it." }, { "$it.." },
        { it.replace(" ", ".") }, { it.replace(" ", ". ") }, { " $it " }, { it.replace(" ", "\t") },
        { it.replace(" ", " ") }, { it.replace(" ", "  ") }, { ".$it" }, { "${it}s" }, { " $it " },
    )
    val out = mutableListOf<String>()
    val names = if (full) unitNames + freeWords else unitNames
    for (n in names) for (v in (if (full) variants else variants.take(6))) out += v(n)
    out += listOf(
        "T", "Tb", "TB", "Tbs", "TBS", "t", "T.", "Tbs.", "TBS..", "tB", "tbS", "t.", "T ", " t ", "t..", "İN", "İn",
        "ＣＵＰ", "fl.oz.", "fl. oz", "FL. OZ.", "Fl Oz", "fl oz.", "fl oz", "fl\toz", "fl \n oz", "cup\u0085",
        "\u0085cup", "cup﻿", "c\u001Fup", "cup\u001F", "", " ", ".", "..", "...", "large", "onion", "Ｔ", "KG.",
        "K.G.", "k.g", "fl..oz", "fl . oz", "f l oz", "Ml", "mL.", "LB", "Lbs.", "IN", "In.", "tbsp.", "TBSP", "Tbsp",
        "tblsp.", "fluid  ounces", "fluid.ounces", "c", "C", "C.", "L.", "l.", "Kilo", "ΣΣ", "İ", "ǅ",
    )
    return out.distinct()
}

private fun freeUnitWords(full: Boolean): List<String> {
    val out = mutableListOf<String>()
    for (w in freeWords) {
        out += w
        if (full) { out += w.uppercase(); out += "$w."; out += " ${w.replaceFirstChar { it.uppercaseChar() }}. "; out += "${w}s" }
    }
    out += listOf(
        "bean", "beans", "glass", "glasses", "", "s", "ss", ".", "..", "Cloves.", "LOAVES", "İ", "leaf", "leaves",
        "boxs", "sprig.", "pinch ", " Pinches. ", "CAN.", "Cans..", " clove", "clove ", "box\t", "ΣΣ",
        "Bus", "bunch.es", "tin.", "Ear",
    )
    return out.distinct()
}

private val convertAmounts = listOf(
    0.0, -0.0, 0.01, 0.05, 0.1, 0.125, 0.2, 0.25, 1.0 / 3, 0.4, 0.5, 0.6, 2.0 / 3, 0.75, 0.9, 1.0, 1.25, 1.5, 2.0,
    2.5, 3.0, 4.0, 5.0, 6.0, 7.5, 8.0, 10.0, 12.0, 15.0, 16.0, 20.0, 25.0, 30.0, 33.3, 50.0, 60.0, 75.0, 100.0, 113.0,
    125.0, 200.0, 250.0, 300.0, 454.0, 500.0, 750.0, 999.0, 1000.0, 1500.0, 2000.0, 3785.0, 5000.0, 1e6, -1.0, -250.0,
    Double.NaN, Double.POSITIVE_INFINITY, 1e300,
)

private fun amountsFor(full: Boolean): List<Amount> {
    val out = mutableListOf<Amount>()
    for (a in convertAmounts) out += Amount(a)
    for ((i, a) in convertAmounts.withIndex()) if (i % (if (full) 3 else 6) == 0) out += Amount(a, a * 2 + 1)
    out += Amount(1.0, 1.0)
    if (full) {
        val r = Random(11)
        repeat(3000) { out += Amount(r.nextDouble() * 3000) }
        repeat(1000) { out += Amount(r.nextDouble() * 20) }
        repeat(500) { val a = r.nextDouble() * 50; out += Amount(a, a + r.nextDouble() * 50) }
    }
    return out
}

fun main(args: Array<String>) {
    val dir = File(args[0])
    for (full in listOf(false, true)) {
        val obj = buildJsonObject {
            put("format", JsonArray(fractionValues(full).map { v ->
                row(d(v), s(Fractions.format(v)), d(Fractions.roundFriendly(v)), s(guard { Fractions.decimal(v) }),
                    s(guard { Fractions.decimal(v, 3) }))
            }))
            put("parse", JsonArray(parseTexts(full).map { t -> row(s(t), d(Fractions.parse(t))) }))
            put("toLongOrNull", JsonArray(listOf(
                "0", "1", "-1", "+1", "+", "-", "", "00", "٣", "١٢", "１２", "9223372036854775807", "9223372036854775808",
                "-9223372036854775808", "-9223372036854775809", "99999999999999999999", " 1", "1 ", "0x10", "1_000",
                "1.0", "−1", "٠١٢٣٤٥٦٧٨٩", "۰۱۲", "०१२", "๑๒", "１", "𝟏", "+-1", "--1", "1-", "a", "Ⅻ", "²",
                "+9223372036854775807", "-0", "+0", "0000000000000000000000000000001", "922337203685477580",
                "9223372036854775806", "-9223372036854775807", "꘠꘡", "᥆᥇", "᧐᧑᧚", "၀၁", "႐႑", "߀߁", "௦௧", "꣐", "\u0000",
            ).map { t -> row(s(t), s(t.toLongOrNull()?.toString())) }))
            put("parseUnit", JsonArray(unitTokens(full).map { t -> row(s(t), s(UnitConverter.parseUnit(t)?.name)) }))
            put("freeUnits", JsonArray(freeUnitWords(full).map { w ->
                row(s(w), JsonPrimitive(FreeUnits.isFreeUnit(w)), s(FreeUnits.singular(w)), s(FreeUnits.inflect(w, false)),
                    s(FreeUnits.inflect(w, true)))
            }))
            put("convert", JsonArray(buildList {
                for (a in amountsFor(full)) for (u in MeasureUnit.entries) for (sys in UnitSystem.entries) {
                    if (!full && u.us == (sys == UnitSystem.US)) continue
                    val res = try { UnitConverter.convert(a, u, sys) } catch (e: Exception) { null }
                    add(row(d(a.min), d(a.max), s(u.name), s(sys.name),
                        if (res == null) s("!") else row(d(res.first.min), d(res.first.max), s(res.second.name))))
                }
            }))
            put("factor", JsonArray(buildList {
                for (b in listOf<Int?>(null, -1, 0, 1, 2, 3, 4, 6, 7, 12)) for (t in listOf(0, 1, 2, 3, 4, 6, 8, 12, 100)) {
                    add(row(if (b == null) JsonNull else JsonPrimitive(b), JsonPrimitive(t), d(Scaler.factor(b, t))))
                }
            }))
            val displayAmounts: List<Amount?> = listOf(null) + (if (full) amountsFor(true).take(150) else listOf(
                Amount(0.125), Amount(1.0 / 3), Amount(0.5), Amount(1.0), Amount(1.5), Amount(3.0), Amount(16.0),
                Amount(250.0), Amount(1.0, 2.0), Amount(0.5, 1.0), Amount(Double.NaN),
            ))
            val units: List<MeasureUnit?> = listOf<MeasureUnit?>(null) + MeasureUnit.entries
            val unitTexts = listOf(null, "cloves", "can", "Pinch.", " bunch ", "glass", "", "box", "  ")
            val names = listOf("garlic" to null, " milk " to "warm", "" to "to taste", "salt" to "  ", "" to null)
            val factors = if (full) listOf(1.0, 0.5, 1.5, 3.0, 2.0, 0.25, 1.0 / 3, 48.0, 0.0) else listOf(1.5)
            var n = 0
            put("display", JsonArray(buildList {
                for (amount in displayAmounts) for (unit in units) for (ut in (if (unit == null) unitTexts else listOf(null)))
                    for (f in factors) for (sys in UnitSystem.entries) {
                        val (name, note) = names[n++ % names.size]
                        val ing = Ingredient(raw = "x", amount = amount, unit = unit, unitText = ut, name = name, note = note)
                        val res = try { IngredientFormatter.display(ing, f, sys) } catch (e: Exception) { null }
                        add(row(d(amount?.min), d(amount?.max), s(unit?.name), s(ut), s(name), s(note), d(f), s(sys.name),
                            if (res == null) s("!") else row(s(res.amountText), s(res.rest), s(res.full))))
                    }
            }))
        }
        File(dir, if (full) "units_parity_full.json" else "units_parity.json").writeText(Json.encodeToString(JsonElement.serializer(), obj))
    }
    val json = Json { encodeDefaults = true }
    val raws = listOf(
        "3 lb ripe tomatoes, halved", "6 cloves garlic, peeled", "½ cup heavy cream", "6 eggs", "2 cans crushed tomatoes",
        "1 can crushed tomatoes", "2 cloves garlic", "1 pinch salt", "Kosher salt, to taste", "1 cup flour",
        "2-3 tbsp olive oil", "2 to 3 tbsp olive oil", "1 tsp salt", "1 tsp vanilla", "4 tbsp butter", "2 tbsp butter",
        "5 tbsp water", "3 lb ripe tomatoes", "6 cloves garlic", "200 g flour", "100 g flour", "240 ml milk",
    )
    File(dir, "parsed.txt").writeText(raws.joinToString("\n") { "$it\t" + json.encodeToString(Ingredient.serializer(), IngredientParser.parse(it)) })
}
