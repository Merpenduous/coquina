package aiharness

// Runs the real Kotlin FakeRecipeAi / Simplifier (compiled read-only into ../harness/out; this file is compiled as a
// friend module so `internal` members are visible) over corpus.json and writes every output for
// test/domain/ai/fake_recipe_ai_parity_test.dart. Non-ASCII chars are written as \uXXXX escapes.

import digital.bluegrass.coquina.domain.ai.FakeRecipeAi
import digital.bluegrass.coquina.domain.ai.Simplifier
import digital.bluegrass.coquina.domain.model.Ingredient
import digital.bluegrass.coquina.domain.model.Recipe
import digital.bluegrass.coquina.domain.model.Step
import digital.bluegrass.coquina.domain.parse.IngredientParser
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.*
import java.io.File

fun str(e: JsonElement?): String? = if (e == null || e is JsonNull) null else e.jsonPrimitive.content
fun int(e: JsonElement?): Int? = if (e == null || e is JsonNull) null else e.jsonPrimitive.int
fun js(s: String?): JsonElement = if (s == null) JsonNull else JsonPrimitive(s)
fun jl(xs: List<String>): JsonArray = JsonArray(xs.map { JsonPrimitive(it) })
fun strs(e: JsonElement?): List<String> = e?.jsonArray?.map { it.jsonPrimitive.content } ?: emptyList()

fun stepJson(s: Step): JsonObject = buildJsonObject {
    put("t", s.text)
    put("s", js(s.section))
    put("r", JsonArray(s.ingredientRefs.map { JsonPrimitive(it) }))
    put("d", js(s.detail))
    put("h", jl(s.highlights))
}

fun error(t: Throwable): JsonObject = buildJsonObject { put("error", t.javaClass.simpleName) }

inline fun guard(f: () -> JsonElement): JsonElement = try { f() } catch (t: Throwable) { error(t) }

fun asciiJson(e: JsonElement): String {
    val s = e.toString()
    val b = StringBuilder(s.length + 1024)
    for (c in s) if (c.code >= 0x7F) b.append(String.format("\\u%04X", c.code)) else b.append(c)
    return b.toString()
}

fun main(args: Array<String>) {
    val corpus = Json.parseToJsonElement(File(args[0]).readText(Charsets.UTF_8)).jsonObject
    val ai = FakeRecipeAi()
    val out = buildJsonObject {
        put("texts", JsonArray(corpus["texts"]!!.jsonArray.map { e ->
            val t = e.jsonPrimitive.content
            buildJsonArray {
                add(t)
                add(guard { JsonPrimitive(Simplifier.shorten(t)) })
                add(guard { JsonPrimitive(Simplifier.sentences(t)) })
                add(guard { JsonPrimitive(FakeRecipeAi.collapse(t)) })
                add(guard { JsonPrimitive(FakeRecipeAi.isJunk(t)) })
                add(guard { jl(FakeRecipeAi.tokens(t)) })
            }
        }))
        put("joins", JsonArray(corpus["joins"]!!.jsonArray.map { e ->
            val (a, b) = strs(e)
            buildJsonArray { add(a); add(b); add(guard { JsonPrimitive(Simplifier.join(a, b)) }) }
        }))
        put("simplify", JsonArray(corpus["recipes"]!!.jsonArray.map { e ->
            val o = e.jsonObject
            guard {
                val r = Recipe(
                    id = "r",
                    title = str(o["title"])!!,
                    ingredients = strs(o["ingredients"]).map { IngredientParser.parse(it) },
                    steps = o["steps"]!!.jsonArray.map { s ->
                        val so = s.jsonObject
                        Step(str(so["text"])!!, section = str(so["section"]), detail = str(so["detail"]),
                            highlights = strs(so["highlights"]))
                    },
                )
                val viaAi = runBlocking { ai.simplify(r) }
                val direct = Simplifier.simplify(r)
                check(viaAi == direct)
                JsonArray(direct.map { stepJson(it) })
            }
        }))
        put("cleanUp", JsonArray(corpus["cleanups"]!!.jsonArray.map { e ->
            val o = e.jsonObject
            guard {
                val r = Recipe(
                    id = "c",
                    title = str(o["title"])!!,
                    description = str(o["description"])!!,
                    ingredients = o["ingredients"]!!.jsonArray.map { i ->
                        val io = i.jsonObject
                        val p = str(io["parse"])
                        if (p != null) IngredientParser.parse(p)
                        else Ingredient(raw = str(io["raw"])!!, name = str(io["name"])!!, note = str(io["note"]),
                            unitText = str(io["unitText"]))
                    },
                    steps = strs(o["steps"]).map { Step(it) },
                )
                val res = runBlocking { ai.cleanUp(r) }
                buildJsonObject {
                    put("title", res.recipe.title)
                    put("description", res.recipe.description)
                    put("ingredients", jl(res.recipe.ingredients.map { it.toString() }))
                    put("steps", JsonArray(res.recipe.steps.map { stepJson(it) }))
                    put("removed", res.removedLines)
                    put("summary", res.summary)
                    put("same", res.recipe == r.copy(title = res.recipe.title, description = res.recipe.description,
                        ingredients = res.recipe.ingredients, steps = res.recipe.steps))
                }
            }
        }))
        put("tags", JsonArray(corpus["tagRecipes"]!!.jsonArray.map { e ->
            val o = e.jsonObject
            guard {
                val r = Recipe(
                    id = "t",
                    title = str(o["title"])!!,
                    prepMinutes = int(o["prep"]),
                    cookMinutes = int(o["cook"]),
                    totalMinutes = int(o["total"]),
                    ingredients = strs(o["ingredients"]).map { IngredientParser.parse(it) },
                    steps = strs(o["steps"]).map { Step(it) },
                    tags = strs(o["tags"]),
                )
                jl(runBlocking { ai.suggestTags(r) })
            }
        }))
        put("subs", JsonArray(corpus["subs"]!!.jsonArray.map { e ->
            val n = e.jsonPrimitive.content
            buildJsonArray { add(n); add(guard { js(runBlocking { ai.substitute(n) }) }) }
        }))
        put("targets", JsonArray(corpus["targets"]!!.jsonArray.map { e ->
            val n = e.jsonPrimitive.int
            buildJsonArray { add(n); add(Simplifier.targetCount(n)) }
        }))
        put("constants", buildJsonArray { add(Simplifier.MAX_CHARS); add(Simplifier.MAX_SENTENCES) })
    }
    File(args[1]).writeText(asciiJson(out), Charsets.US_ASCII)
}
