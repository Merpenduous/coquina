package harness

// Runs the real Kotlin DuplicateChecker (Misc.kt, compiled read-only into ../harness/out; this is a friend module so
// the internal normaliseTitle/normaliseUrl are visible) over corpus.json and writes
// test/domain/duplicate_checker_parity.json: the inputs plus Kotlin's answers.

import digital.bluegrass.coquina.domain.DuplicateChecker
import digital.bluegrass.coquina.domain.model.Recipe
import digital.bluegrass.coquina.domain.parse.IngredientParser
import kotlinx.serialization.json.*
import java.io.File

fun q(s: String?): String {
    if (s == null) return "null"
    val b = StringBuilder("\"")
    for (c in s) {
        when {
            c == '"' -> b.append("\\\"")
            c == '\\' -> b.append("\\\\")
            c.code < 0x20 || c.code >= 0x7F -> b.append("\\u").append(String.format("%04x", c.code))
            else -> b.append(c)
        }
    }
    return b.append('"').toString()
}

fun str(e: JsonElement): String? = if (e is JsonNull) null else e.jsonPrimitive.content

fun main(args: Array<String>) {
    val corpus = Json.parseToJsonElement(File(args[0]).readText()).jsonObject
    val out = StringBuilder("{\n")

    out.append("\"titles\": [\n")
    out.append(corpus["titles"]!!.jsonArray.joinToString(",\n") { e ->
        val t = str(e)!!
        "[${q(t)},${q(DuplicateChecker.normaliseTitle(t))}]"
    })
    out.append("\n],\n\"urls\": [\n")
    out.append(corpus["urls"]!!.jsonArray.joinToString(",\n") { e ->
        val u = str(e)
        "[${q(u)},${q(DuplicateChecker.normaliseUrl(u))}]"
    })

    val raw = corpus["recipes"]!!.jsonArray.map { it.jsonObject }
    val recipes = raw.map { m ->
        Recipe(
            id = str(m["id"]!!)!!,
            title = str(m["title"]!!)!!,
            sourceUrl = str(m["url"]!!),
            ingredients = m["ings"]!!.jsonArray.map { IngredientParser.parse(str(it)!!) },
        )
    }
    out.append("\n],\n\"recipes\": [\n")
    out.append(raw.joinToString(",\n") { m ->
        "{\"id\":${q(str(m["id"]!!))},\"title\":${q(str(m["title"]!!))},\"url\":${q(str(m["url"]!!))}," +
            "\"ings\":[${m["ings"]!!.jsonArray.joinToString(",") { q(str(it)) }}]}"
    })
    val prints = recipes.map { DuplicateChecker.print(it) }
    out.append("\n],\n\"prints\": [\n")
    out.append(prints.joinToString(",\n") { q(it.toString()) })

    fun code(r: Any?): Char = when (r?.toString()) {
        null -> '.'
        "SAME_SOURCE_URL" -> 'U'
        "SAME_TITLE" -> 'T'
        "SIMILAR_TITLE_AND_INGREDIENTS" -> 'S'
        else -> error("reason $r")
    }
    out.append("\n],\n\"compare\": [\n")
    out.append(prints.joinToString(",\n") { a -> q(prints.map { b -> code(DuplicateChecker.compare(a, b)) }.joinToString("")) })

    out.append("\n],\n\"find\": [\n")
    out.append(recipes.joinToString(",\n") { c ->
        val m = DuplicateChecker.find(c, recipes)
        q(if (m == null) "null" else "${m.reason}:${recipes.indexOfFirst { it === m.existing }}")
    })
    out.append("\n],\n\"findTail\": [\n")
    out.append(recipes.indices.joinToString(",\n") { i ->
        val tail = recipes.subList(i + 1, recipes.size)
        val m = DuplicateChecker.find(recipes[i].copy(id = ""), tail)
        q(if (m == null) "null" else "${m.reason}:${recipes.indexOfFirst { it === m.existing }}")
    })
    out.append("\n],\n\"findOthers\": [\n")
    out.append(recipes.indices.joinToString(",\n") { i ->
        val others = recipes.filterIndexed { j, _ -> j != i }
        val m = DuplicateChecker.find(recipes[i], others)
        q(if (m == null) "null" else "${m.reason}:${recipes.indexOfFirst { it === m.existing }}")
    })
    out.append("\n]\n}\n")
    File(args[1]).writeText(out.toString())
    val counts = out.toString()
    println("titles=${corpus["titles"]!!.jsonArray.size} urls=${corpus["urls"]!!.jsonArray.size} recipes=${recipes.size} bytes=${counts.length}")
}
