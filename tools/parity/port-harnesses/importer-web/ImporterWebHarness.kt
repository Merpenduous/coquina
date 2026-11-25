// Runs the real Kotlin :importer (root package + recipekeeper) over corpus.json and writes expected.json for the Dart
// parity test. Compiled together with the importer's main sources so `internal` members are visible.
//
//   java -cp <classpath> digital.bluegrass.coquina.importer.ImporterWebHarnessKt <corpus.json> <fixtures-dir> <out.json>
package digital.bluegrass.coquina.importer

import digital.bluegrass.coquina.importer.recipekeeper.RecipeKeeperHtmlParser
import digital.bluegrass.coquina.importer.recipekeeper.RecipeKeeperMapper
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import org.jsoup.Jsoup
import org.jsoup.nodes.Entities
import org.jsoup.parser.Parser
import java.awt.image.BufferedImage
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.Base64
import javax.imageio.ImageIO

private fun str(s: String?): JsonElement = if (s == null) JsonNull else JsonPrimitive(s)
private fun int(i: Int?): JsonElement = if (i == null) JsonNull else JsonPrimitive(i)
private fun strs(l: List<String?>): JsonArray = JsonArray(l.map { str(it) })

private fun parsed(p: ParsedRecipe?): JsonElement {
    if (p == null) return JsonNull
    val d = p.draft
    return buildJsonObject {
        put("method", p.method.name)
        put("missing", JsonArray(p.missing.map { JsonPrimitive(it.name) }))
        put("title", d.title)
        put("description", d.description)
        put("servings", int(d.servings))
        put("yieldText", str(d.yieldText))
        put("prepMinutes", int(d.prepMinutes))
        put("cookMinutes", int(d.cookMinutes))
        put("totalMinutes", int(d.totalMinutes))
        put("ingredients", strs(d.ingredients))
        put("steps", strs(d.steps))
        put("sourceUrl", str(d.sourceUrl))
        put("sourceName", str(d.sourceName))
        put("photo", str(d.photo))
        put("tags", strs(d.tags))
        put("ingredientSections", strs(p.ingredientSections))
        put("stepSections", strs(p.stepSections))
    }
}

private fun <T> guarded(f: () -> T): T? = try { f() } catch (e: Throwable) { null }

@OptIn(ExperimentalSerializationApi::class)
private val lenient = Json { isLenient = true; ignoreUnknownKeys = true; allowTrailingComma = true; allowComments = true }

fun main(args: Array<String>) {
    val corpus = Json.parseToJsonElement(File(args[0]).readText(Charsets.UTF_8)).jsonObject
    val fixtures = File(args[1])
    fun list(key: String) = corpus[key]!!.jsonArray
    fun strings(key: String) = list(key).map { it.jsonPrimitive.content }
    val parser = JsoupRecipeParser()

    val out = buildJsonObject {
        put("fixtures", buildJsonArray {
            for (f in list("fixtures")) {
                val name = f.jsonObject["name"]!!.jsonPrimitive.content
                val url = f.jsonObject["url"]!!.jsonPrimitive.content
                val html = File(fixtures, name).readText(Charsets.UTF_8)
                add(buildJsonObject {
                    put("name", name)
                    put("url", url)
                    put("parsed", parsed(parser.parse(html, url)))
                    put("blocked", JsoupRecipeParser.looksBlocked(Jsoup.parse(html)))
                })
            }
        })
        put("snippets", buildJsonArray {
            for (s in strings("snippets")) {
                val doc = Jsoup.parse(s, "https://base.test/dir/page")
                val body = doc.body()
                add(buildJsonObject {
                    put("in", s)
                    put("docText", doc.text())
                    put("bodyText", body.text())
                    put("bodyHtml", body.html())
                    put("bodyWhole", body.wholeText())
                    put("title", doc.title())
                    put("elements", buildJsonArray {
                        for (el in body.allElements.drop(1)) add(buildJsonObject {
                            put("tag", el.tagName())
                            put("text", el.text())
                            put("html", el.html())
                            put("data", el.data())
                            put("own", el.childrenSize())
                            put("absSrc", el.attr("abs:src"))
                        })
                    })
                    put("linesOfBodyHtml", strs(TextUtils.linesOf(body.html())))
                    put("selectP", JsonPrimitive(doc.select("p").size))
                    put("selectItemprop", JsonPrimitive(doc.select("[itemprop=name]").size))
                })
            }
        })
        put("clean", buildJsonArray { for (s in strings("clean")) add(buildJsonObject { put("in", s); put("out", TextUtils.clean(s)) }) })
        put("linesOf", buildJsonArray {
            for (s in strings("linesOf")) add(buildJsonObject {
                put("in", s)
                put("lines", strs(TextUtils.linesOf(s)))
                put("split", strs(TextUtils.splitInstructions(s)))
                put("strip", TextUtils.stripStepNumber(s))
            })
        })
        put("minutes", buildJsonArray {
            for (s in strings("minutes")) add(buildJsonObject {
                put("in", s); put("minutes", int(TextUtils.minutes(s))); put("exact", int(TextUtils.exactMinutes(s)))
            })
        })
        put("yield", buildJsonArray {
            for (s in strings("yield")) {
                val y = TextUtils.yieldOf(s)
                add(buildJsonObject {
                    put("in", s); put("servings", int(y.servings)); put("yieldText", str(y.yieldText))
                    put("servingsIn", int(TextUtils.servingsIn(s)))
                })
            }
        })
        put("tags", buildJsonArray {
            for (t in list("tags")) {
                val raw = t.jsonObject["raw"]!!.jsonArray.map { it.jsonPrimitive.content }
                val title = t.jsonObject["title"]!!.jsonPrimitive.content
                add(buildJsonObject { put("raw", strs(raw)); put("title", title); put("out", strs(TextUtils.tags(raw, title))) })
            }
        })
        put("urls", buildJsonArray {
            for (u in list("urls")) {
                val url = u.jsonObject["url"]!!.jsonPrimitive.content
                val base = u.jsonObject["base"]!!.jsonPrimitive.content
                add(buildJsonObject {
                    put("url", url); put("base", base)
                    put("resolved", str(TextUtils.resolveUrl(url, base)))
                    put("host", str(TextUtils.hostName(url)))
                })
            }
        })
        put("normalise", buildJsonArray {
            for (s in strings("normalise")) add(buildJsonObject { put("in", s); put("out", str(WebRecipeImporter.normalise(s)?.toString())) })
        })
        put("unescape", buildJsonArray {
            for (s in strings("unescape")) add(buildJsonObject {
                put("in", s)
                put("text", Parser.unescapeEntities(s, false))
                put("attr", Parser.unescapeEntities(s, true))
                put("parsedText", Jsoup.parse("<p>$s</p>").selectFirst("p")!!.text())
                put("parsedAttr", Jsoup.parse("<p title=\"$s\"></p>").selectFirst("p")!!.attr("title"))
            })
        })
        put("jsonld", buildJsonArray {
            for (s in strings("jsonld")) add(buildJsonObject {
                put("in", s)
                put("out", str(guarded { lenient.parseToJsonElement(s).toString() }))
            })
        })
        put("rkYield", buildJsonArray {
            for (s in strings("rkYield")) {
                val (n, t) = RecipeKeeperHtmlParser.yieldOf(s)
                add(buildJsonObject { put("in", s); put("servings", int(n)); put("text", str(t)) })
            }
        })
        put("rkHeading", buildJsonArray { for (s in strings("rkHeading")) add(buildJsonObject { put("in", s); put("out", RecipeKeeperHtmlParser.isHeading(s)) }) })
        put("courseOf", buildJsonArray { for (s in strings("courseOf")) add(buildJsonObject { put("in", s); put("out", str(RecipeKeeperMapper.courseOf(s)?.name)) }) })
        put("titleCase", buildJsonArray {
            for (s in strings("titleCase")) add(buildJsonObject {
                put("in", s); put("mapper", RecipeKeeperMapper.titleCase(s)); put("text", TextUtils.titleCase(s))
            })
        })
        put("doubles", buildJsonArray {
            for (s in strings("doubles")) add(buildJsonObject { put("in", s); put("out", str(s.toDoubleOrNull()?.toString())) })
        })
        put("entities", buildJsonObject {
            put("base", strs(strings("entityNames").filter { Entities.isBaseNamedEntity(it) }))
            put("named", strs(strings("entityNames").filter { Entities.isNamedEntity(it) }))
        })
        put("pages", buildJsonArray {
            for (s in strings("pages")) add(buildJsonObject {
                put("in", s)
                put("parsed", parsed(guarded { parser.parse(s, "https://www.page.test/r/1") }))
            })
        })
        put("rkHtml", buildJsonArray {
            for (s in strings("rkHtml")) {
                val p = RecipeKeeperHtmlParser.parse(s.toByteArray(Charsets.UTF_8)) { src -> if (src.contains("_2")) null else src }
                add(buildJsonObject {
                    put("in", s)
                    put("warnings", strs(p.warnings))
                    put("recipes", buildJsonArray {
                        for (r in p.recipes) add(buildJsonObject {
                            put("recipeId", r.recipeId)
                            put("title", r.title)
                            put("favourite", r.favourite)
                            put("rating", r.rating)
                            put("course", str(r.course))
                            put("categories", strs(r.categories))
                            put("source", str(r.source))
                            put("notes", r.notes)
                            put("nutrition", JsonObject(r.nutrition.mapValues { JsonPrimitive(it.value) }))
                            put("photoEntries", strs(r.photoEntries))
                            put("servings", int(r.draft.servings))
                            put("yieldText", str(r.draft.yieldText))
                            put("prepMinutes", int(r.draft.prepMinutes))
                            put("ingredients", strs(r.draft.ingredients))
                            put("ingredientSections", strs(r.ingredientSections))
                            put("steps", strs(r.draft.steps))
                            put("stepSections", strs(r.stepSections))
                            put("tags", strs(r.draft.tags))
                            val m = RecipeKeeperMapper.toRecipe(r)
                            put("mapped", buildJsonObject {
                                put("sourceUrl", str(m.sourceUrl))
                                put("sourceName", str(m.sourceName))
                                put("tags", strs(m.tags))
                                put("courses", JsonArray(m.courses.map { JsonPrimitive(it.name) }))
                                put("rating", int(m.rating))
                                put("notes", m.notes)
                            })
                        })
                    })
                })
            }
        })
        put("jpegs", buildJsonObject {
            for (rgb in listOf(0xE0A030, 0x40A040, 0xA03020)) {
                val img = BufferedImage(8, 8, BufferedImage.TYPE_INT_RGB)
                for (x in 0 until 8) for (y in 0 until 8) img.setRGB(x, y, rgb)
                val bytes = ByteArrayOutputStream().also { ImageIO.write(img, "jpg", it) }.toByteArray()
                put(Integer.toHexString(rgb), Base64.getEncoder().encodeToString(bytes))
            }
        })
    }
    File(args[2]).writeText(out.toString(), Charsets.UTF_8)
    println("wrote " + args[2])
}
