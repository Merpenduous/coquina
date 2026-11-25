package harness

// Runs the real Kotlin tidy code (compiled read-only into ../harness/out; friend module so internals are visible)
// over corpus.json and writes inputs plus expected values for test/domain/tidy/tidy_parity_test.dart.
// Every string is written ASCII-escaped; results are Kotlin toString() texts, so doubles compare bit-exactly.

import digital.bluegrass.coquina.domain.model.*
import digital.bluegrass.coquina.domain.parse.IngredientParser
import digital.bluegrass.coquina.domain.tidy.*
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

fun ser(e: JsonElement): String = when (e) {
    is JsonNull -> "null"
    is JsonPrimitive -> if (e.isString) q(e.content) else e.content
    is JsonArray -> e.joinToString(",", "[", "]") { ser(it) }
    is JsonObject -> e.entries.joinToString(",", "{", "}") { (k, v) -> q(k) + ":" + ser(v) }
}

fun arr(xs: List<String>): String = xs.joinToString(",", "[", "]")

fun run(f: () -> Any?): String = try {
    f().toString()
} catch (e: Throwable) {
    "THROWS " + e.javaClass.simpleName
}

val json = Json { ignoreUnknownKeys = true }

fun strs(e: JsonElement): List<String> = e.jsonArray.map { it.jsonPrimitive.content }

fun recipeOf(spec: JsonElement): Recipe {
    val o = spec.jsonObject
    var r = json.decodeFromJsonElement(Recipe.serializer(), o["r"]!!)
    o["lines"]?.let { l -> r = r.copy(ingredients = strs(l).map { IngredientParser.parse(it) }) }
    o["steps"]?.let { s -> r = r.copy(steps = strs(s).map { Step(it) }) }
    o["gen"]?.let { g ->
        val a = g.jsonArray
        val line = a[1].jsonPrimitive.content
        val tag = a[3].jsonPrimitive.content
        r = r.copy(
            ingredients = (0 until a[0].jsonPrimitive.int).map { IngredientParser.parse("$it $line") },
            tags = (0 until a[2].jsonPrimitive.int).map { "$tag$it" },
        )
    }
    return r
}

fun main(args: Array<String>) {
    val corpus = Json.parseToJsonElement(File(args[0]).readText()).jsonObject
    val out = StringBuilder("{\n")

    out.append("\"texts\":[\n")
    out.append(corpus["texts"]!!.jsonArray.joinToString(",\n") { e ->
        val t = e.jsonPrimitive.content
        arr(listOf(q(t), q(run { CleanUpLogic.withoutNumbering(t, 0) }), q(run { CleanUpLogic.withoutNumbering(t, 1) }),
            q(run { CleanUpLogic.withoutNumbering(t, 2) }), q(run { PantryTidy.keyOf(t) })))
    })
    out.append("],\n")

    out.append("\"foodPairs\":[\n")
    out.append(corpus["foodPairs"]!!.jsonArray.joinToString(",\n") { e ->
        val (a, b) = strs(e)
        arr(listOf(q(a), q(b), q(run { CleanUpLogic.sameFood(a, b) })))
    })
    out.append("],\n")

    out.append("\"stepPairs\":[\n")
    out.append(corpus["stepPairs"]!!.jsonArray.joinToString(",\n") { e ->
        val a = e.jsonArray[0].jsonPrimitive.content
        val b = e.jsonArray[1].jsonPrimitive.content
        val foods = strs(e.jsonArray[2]).toSet()
        arr(listOf(q(a), q(b), ser(e.jsonArray[2]), q(run { CleanUpLogic.sameStep(a, b, foods) })))
    })
    out.append("],\n")

    out.append("\"clean\":[\n")
    out.append(corpus["clean"]!!.jsonArray.joinToString(",\n") { e ->
        val o = e.jsonObject
        val recipe = recipeOf(o["recipe"]!!)
        val c = o["cleaned"]!!.jsonArray
        val cleaned = CleanedText(c[0].jsonPrimitive.content, strs(c[1]), strs(c[2]), strs(c[3]))
        val applied = try { CleanUpLogic.apply(recipe, cleaned) } catch (t: Throwable) { null }
        "{" + listOf(
            "\"recipe\":" + ser(o["recipe"]!!), "\"cleaned\":" + ser(c),
            "\"check\":" + q(run { CleanUpLogic.check(recipe, cleaned) }),
            "\"diff\":" + q(run { CleanUpLogic.diff(recipe, cleaned) }),
            "\"apply\":" + q(run { CleanUpLogic.apply(recipe, cleaned) }),
            "\"sameText\":" + q(run { applied?.let { CleanUpLogic.sameText(recipe, it) } }),
            "\"payload\":" + q(run { CleanUpLogic.payload(recipe) }),
            "\"hasText\":" + q(run { CleanUpLogic.hasText(recipe) }),
            "\"tooLong\":" + q(run { CleanUpLogic.tooLong(recipe) }),
        ).joinToString(",") + "}"
    })
    out.append("],\n")

    out.append("\"answers\":[\n")
    out.append(corpus["answers"]!!.jsonArray.joinToString(",\n") { e ->
        val o = e.jsonObject
        val recipe = recipeOf(o["recipe"]!!)
        val text = o["text"]!!.jsonPrimitive.content
        "{" + listOf(
            "\"recipe\":" + ser(o["recipe"]!!), "\"text\":" + q(text),
            "\"parse\":" + q(run { CleanUpLogic.parse(recipe, text) }),
            "\"organize\":" + q(run { OrganizeLogic.parse(listOf(recipe), text) }),
        ).joinToString(",") + "}"
    })
    out.append("],\n")

    out.append("\"organize\":[\n")
    out.append(corpus["organize"]!!.jsonArray.joinToString(",\n") { e ->
        val o = e.jsonObject
        val batch = o["batch"]!!.jsonArray.map { recipeOf(it) }
        val text = o["text"]!!.jsonPrimitive.content
        val parsed = try { OrganizeLogic.parse(batch, text) } catch (t: Throwable) { null }
        val applied = ArrayList<String>()
        val allTags = ArrayList<String>()
        val skipApply = o["skipApply"]?.jsonPrimitive?.boolean == true
        if (parsed is AiAnswer.Ok && !skipApply) {
            parsed.value.forEachIndexed { i, s ->
                allTags += q(s.allTags.toString())
                applied += q(run { OrganizeLogic.apply(batch[i], s, replace = false) })
                applied += q(run { OrganizeLogic.apply(batch[i], s, replace = true) })
            }
        }
        "{" + listOf(
            "\"batch\":" + ser(o["batch"]!!), "\"text\":" + q(text), "\"skipApply\":" + skipApply,
            "\"payload\":" + q(run { OrganizeLogic.payload(batch) }),
            "\"parse\":" + q(run { OrganizeLogic.parse(batch, text) }),
            "\"needs\":" + q(batch.map { OrganizeLogic.needsOrganizing(it) }.toString()),
            "\"applied\":" + arr(applied), "\"allTags\":" + arr(allTags),
        ).joinToString(",") + "}"
    })
    out.append("],\n")

    out.append("\"mergeTags\":[\n")
    out.append(corpus["mergeTags"]!!.jsonArray.joinToString(",\n") { e ->
        val have = strs(e.jsonArray[0])
        val add = strs(e.jsonArray[1])
        arr(listOf(ser(e.jsonArray[0]), ser(e.jsonArray[1]), q(run { OrganizeLogic.mergeTags(have, add) })))
    })
    out.append("],\n")

    out.append("\"usesFor\":[\n")
    out.append(corpus["usesFor"]!!.jsonArray.joinToString(",\n") { e ->
        val n = e.jsonPrimitive.int
        arr(listOf(n.toString(), q(run { OrganizeLogic.usesFor(n) })))
    })
    out.append("],\n")

    out.append("\"boxes\":[\n")
    out.append(corpus["boxes"]!!.jsonArray.joinToString(",\n") { e ->
        val o = e.jsonObject
        val box = o["recipes"]!!.jsonArray.map { recipeOf(it) }
        val notDup = strs(o["notDuplicates"]!!).toSet()
        val groups = try { DuplicateFinder.groups(box, notDup) } catch (t: Throwable) { emptyList() }
        "{" + listOf(
            "\"recipes\":" + ser(o["recipes"]!!), "\"notDuplicates\":" + ser(o["notDuplicates"]!!),
            "\"groups\":" + q(run { DuplicateFinder.groups(box, notDup) }),
            "\"keys\":" + q(run { groups.map { it.key } }),
            "\"merge\":" + q(run { DuplicateFinder.merge(box[0], box.drop(1)) }),
            "\"groupMerges\":" + arr(groups.map { g -> q(run { DuplicateFinder.merge(g.recipes[0], g.recipes.drop(1)) }) }),
            "\"sameContent\":" + q(run {
                listOf(
                    DuplicateFinder.sameContent(box[0], box[1]),
                    DuplicateFinder.sameContent(box[0], box[0].copy(updatedAt = 5, photoRef = "z")),
                    DuplicateFinder.sameContent(box[0], box[0].copy(notes = box[0].notes + "!")),
                )
            }),
            "\"pairKey\":" + q(DuplicateFinder.pairKey(box[1].id, box[0].id)),
        ).joinToString(",") + "}"
    })
    out.append("],\n")

    out.append("\"pantries\":[\n")
    out.append(corpus["pantries"]!!.jsonArray.joinToString(",\n") { e ->
        val items = e.jsonArray.map { json.decodeFromJsonElement(PantryItem.serializer(), it) }
        val merges = try { PantryTidy.merges(items) } catch (t: Throwable) { emptyList() }
        "{" + listOf(
            "\"items\":" + ser(e),
            "\"merges\":" + q(run { PantryTidy.merges(items) }),
            "\"extra\":" + q(run { merges.map { listOf(it.key, it.removed.map { r -> r.id }) } }),
        ).joinToString(",") + "}"
    })
    out.append("]\n}\n")

    File(args[1]).writeText(out.toString())
}
