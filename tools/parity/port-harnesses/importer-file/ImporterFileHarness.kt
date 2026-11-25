// Runs the real Kotlin :importer file package (RecipeFileImporter and its helpers) over a corpus built here and writes
// importer_file_parity.json for the Dart parity test. Compiled together with the importer's main sources so `internal`
// members are visible (see tools/parity/README.md, row importer-file).
//
//   java -cp <classpath> digital.bluegrass.coquina.importer.file.ImporterFileHarnessKt <recipekeeper-html> <out-dir>
//
// Writes <out-dir>/importer_file_parity.json and <out-dir>/jpeg_3366aa.jpg (ImportFixtures.jpeg).
package digital.bluegrass.coquina.importer.file

import digital.bluegrass.coquina.domain.model.Recipe
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import java.awt.image.BufferedImage
import java.io.ByteArrayOutputStream
import java.io.File
import java.security.MessageDigest
import java.util.Base64
import java.util.Random
import java.util.zip.GZIPOutputStream
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import javax.imageio.ImageIO

private fun str(s: String?): JsonElement = if (s == null) JsonNull else JsonPrimitive(s)
private fun int(i: Int?): JsonElement = if (i == null) JsonNull else JsonPrimitive(i)
private fun strs(l: List<String?>): JsonArray = JsonArray(l.map { str(it) })
private fun b64(b: ByteArray) = Base64.getEncoder().encodeToString(b)
private fun sha1(b: ByteArray?): String? = b?.let { MessageDigest.getInstance("SHA-1").digest(it).joinToString("") { x -> "%02x".format(x) } }

// ---- ImportFixtures, as in importer/src/test (the test classes are not compiled here) --------------------------------

lateinit var rkHtml: ByteArray

fun jpegOf(rgb: Int): ByteArray {
    val img = BufferedImage(8, 8, BufferedImage.TYPE_INT_RGB)
    for (x in 0 until 8) for (y in 0 until 8) img.setRGB(x, y, rgb)
    return ByteArrayOutputStream().also { ImageIO.write(img, "jpg", it) }.toByteArray()
}

val jpeg: ByteArray by lazy { jpegOf(0x3366AA) }
val jpeg64: String by lazy { Base64.getEncoder().encodeToString(jpeg) }

fun zip(vararg files: Pair<String, ByteArray>): ByteArray {
    val out = ByteArrayOutputStream()
    ZipOutputStream(out).use { z ->
        for ((n, b) in files) {
            z.putNextEntry(ZipEntry(n))
            z.write(b)
            z.closeEntry()
        }
    }
    return out.toByteArray()
}

fun gzip(b: ByteArray): ByteArray = ByteArrayOutputStream().also { o -> GZIPOutputStream(o).use { it.write(b) } }.toByteArray()

fun paprikaJson(name: String, photo: String? = jpeg64, uid: String = "UID-" + name.replace(' ', '-')) = """{"uid":"$uid","name":"$name","description":"Made up.",
        "ingredients":"1 1/2 cups ingredient one\nFor the glaze:\n2-3 tbsp ingredient two","directions":"Mix it.\n\nBake it.","servings":"4-6",
        "prep_time":"10 mins","cook_time":"1 hr 5 min","total_time":"overnight","rating":4,"categories":["Dinner","Test Bakes"],
        "notes":"Line one\nLine two","difficulty":"Easy","source":"Test Notebook","source_url":"https://example.com/$uid",
        "image_url":"https://example.com/p.jpg","photo_data":${photo?.let { "\"$it\"" }},"photos":[]}"""

fun paprika(vararg names: String): ByteArray = zip(*names.map { "$it.paprikarecipe" to gzip(paprikaJson(it).toByteArray()) }.toTypedArray())

val recipeSage = """{"recipes":[{"@context":"http://schema.org","@type":"Recipe","identifier":"sage-1","name":"Test Dish A",
        "description":"D","image":["https://example.com/a.jpg"],"prepTime":"PT10M","totalTime":"ages","recipeIngredient":["[Base]","1 c flour","[Top]","2 tbsp sugar"],
        "recipeInstructions":[{"@type":"HowToSection","name":"Base"},{"@type":"HowToStep","text":"Mix."},{"@type":"HowToSection","name":"Top"},{"@type":"HowToStep","text":"Sprinkle."}],
        "recipeYield":"4 servings","recipeCategory":["One","Two","Three","Four"],"creditText":"Test Aunt","isBasedOn":"https://example.com/src",
        "comment":[{"@type":"Comment","name":"Author Notes","text":"My note"}],"aggregateRating":{"ratingValue":5,"bestRating":"5"}}]}"""

val jsonLd by lazy {
    """[{"@context":"https://schema.org","@type":["Recipe","Thing"],"name":"Test Soup","recipeIngredient":["1 onion"],"recipeInstructions":"1. Chop. 2. Boil.",
        "aggregateRating":{"ratingValue":4.9},"image":{"@type":"ImageObject","url":"data:image/jpeg;base64,$jpeg64"},"author":{"name":"Test Cook"}},
        {"@graph":[{"@type":"schema:Recipe","name":"Test Stew","recipeIngredient":["2 carrots"],"recipeInstructions":[{"@type":"HowToSection","name":"Start","itemListElement":[{"@type":"HowToStep","text":"Cook <b>well</b>."}]}]}]}]"""
}

fun tandoorRecipe(name: String) = """{"name":"$name","description":"d","keywords":[{"name":"Lunch"},{"name":"Test"}],"working_time":15,"waiting_time":30,"servings":2,
        "servings_text":"","source_url":"https://example.com/t","steps":[{"name":"Dough","instruction":"Knead.","order":0,"ingredients":[
        {"food":{"name":"flour"},"unit":{"name":"g"},"amount":"250.0000","note":"sifted","order":0,"is_header":false,"no_amount":false},
        {"food":null,"unit":null,"amount":0,"note":"Filling","order":1,"is_header":true},
        {"food":{"name":"salt"},"unit":null,"amount":0,"order":2,"no_amount":true}]}]}"""

fun tandoor(): ByteArray = zip(
    "1.zip" to zip("recipe.json" to tandoorRecipe("Test Bread").toByteArray(), "image.jpg" to jpeg),
    "2.zip" to zip("recipe.json" to tandoorRecipe("Test Roll").toByteArray()),
)

val mealieRecipe = """{"id":"0b0b0b0b-1111-2222-3333-444444444444","name":"Test Mealie Dish","slug":"test-mealie-dish","recipe_servings":4.0,"recipe_yield":"",
        "prep_time":"15 minutes","recipe_category":[{"name":"Dinner"}],"tags":[{"name":"Test"}],"rating":3.0,"org_url":"https://example.com/m",
        "recipe_ingredient":[{"title":"Sauce","display":"2 cups tomato"},{"quantity":1.5,"unit":{"name":"tsp"},"food":{"name":"salt"},"note":"fine","display":""}],
        "recipe_instructions":[{"title":"Go","summary":"","text":"Stir."},{"title":"","text":"Serve."}],"notes":[{"title":"Tip","text":"Hot."}]}"""

fun mealieExport() = zip(
    "recipes/test-mealie-dish/test-mealie-dish.json" to mealieRecipe.toByteArray(),
    "recipes/test-mealie-dish/images/original.jpg" to jpeg,
)

const val SECRET = "never-read-me"
fun mealieBackup() = zip(
    "database.json" to """{"users":[{"id":1,"name":"$SECRET","password":"$SECRET"}],"alembic_version":[{"version_num":"x"}],
            "recipes":[{"id":"0b0b0b0b111122223333444444444444","user_id":"$SECRET","name":"Backup Dish","slug":"backup-dish","recipe_servings":4,"group_id":"g1","household_id":"h1"},
            {"id":"2","name":"Other House","group_id":"g1","household_id":"h2"}],
            "recipes_ingredients":[{"recipe_id":"0b0b0b0b111122223333444444444444","position":1,"quantity":2,"unit_id":"u","food_id":"f","note":"diced"},
            {"recipe_id":"0b0b0b0b111122223333444444444444","position":0,"title":"Top","quantity":1,"note":"pinch of salt","original_text":"1 pinch of salt"}],
            "recipe_instructions":[{"recipe_id":"0b0b0b0b111122223333444444444444","position":0,"title":"","summary":"","text":"Cook."}],
            "ingredient_foods":[{"id":"f","name":"onion"}],"ingredient_units":[{"id":"u","name":"cup"}],
            "categories":[{"id":"c","name":"Cat"}],"recipes_to_categories":[{"recipe_id":"0b0b0b0b111122223333444444444444","category_id":"c"}],
            "notes":[{"recipe_id":"0b0b0b0b111122223333444444444444","title":"","text":"N"}]}""".toByteArray(),
    "data/recipes/0b0b0b0b-1111-2222-3333-444444444444/images/original.jpg" to jpeg,
    "data/.secret" to SECRET.toByteArray(),
)

fun mealMaster(title: String = "Test Pot Pie") = listOf(
    "MMMMM----- Recipe via Meal-Master (tm) v8.05",
    "",
    "      Title: $title",
    " Categories: Test, Main dish",
    "      Yield: 6 Servings",
    "",
    "      2 c  Flour".padEnd(41) + "      1 T  Sugar",
    "  1 1/2 ts Salt".padEnd(41) + "      2    Eggs",
    "      1 lb Something with a long name",
    "           -that goes on",
    "",
    "MMMMM---------------------------FILLING-----------------------------",
    "      3    Apples",
    "",
    "  Mix the flour",
    "  and the salt.",
    "",
    "  Bake 40 minutes.",
    "",
    "MMMMM",
    "",
).joinToString("\r\n")

fun mxp(title: String = "Test Cobbler") = listOf(
    "                     *  Exported from  MasterCook  *",
    "",
    "                           $title",
    "",
    "Recipe By     : Test Cook",
    "Serving Size  : 6    Preparation Time :0:30",
    "Categories    : Desserts                         Test Things",
    "",
    "  Amount  Measure       Ingredient -- Preparation Method",
    "--------  ------------  --------------------------------",
    "   2      cups          peaches -- sliced",
    "     1/2  teaspoon      salt",
    "                        ***TOPPING***",
    "   1      cup           oats",
    "                        Cinnamon",
    "",
    "Mix the fruit.",
    "",
    "Bake until done.",
    "",
    "Source:",
    "  \"Test Book\"",
    "T(Cook Time):",
    "  \"0:45\"",
    "",
    "                   - - - - - - - - - - - - - - - - - - ",
    "",
    "Per serving: 100 Calories",
    "",
    "NOTES : Keep it warm.",
    "",
    "Nutr. Assoc. : 0 0 0",
    "",
).joinToString("\n")

val mx2 = "<?xml version=\"1.0\" standalone=\"yes\" encoding=\"ISO-8859-1\"?>\n<!DOCTYPE mx2 SYSTEM \"mx2.dtd\">\n" +
    "<mx2 source=\"MasterCook\"><Summ><Nam>Test Pan Cake</Nam></Summ>" +
    "<RcpE name=\"Test Pan Cake\" author=\"A & B\"><Serv qty=\"8\"/><PrpT elapsed=\"0:20\"/><CatS><CatT>Cakes</CatT></CatS>" +
    "<IngR name=\"butter\" unit=\"cup\" qty=\"1/2\"><IPrp>melted</IPrp></IngR><IngR name=\"one 6\" pan\" unit=\"\" qty=\"1\"></IngR>" +
    "<IngR name=\"===Icing===\" unit=\"\" qty=\"\"/><IngR name=\"sugar\" unit=\"cups\" qty=\"2\"/>" +
    "<DirS><DirT>Beat\u0005 it.</DirT><DirT>Bake it.</DirT></DirS><Desc>Nice</Desc><Srce>Test Source</Srce>" +
    "<AltS label=\"Internet Address\" source=\"http://example.com/x\"/><RatS><RatE name=\"Taste\" value=\"8\"/></RatS><Note>Keep.</Note></RcpE>" +
    "<RcpE name=\"Second\"><DirS><DirT>Go.</DirT></DirS></RcpE></mx2>"

fun fdx(image: String = jpeg64, extra: String = "") = "<?xml version=\"1.0\"?><fdx><Recipes><Recipe Name=\"Test Pie\" Servings=\"8\" PreparationTime=\"20 minutes\" RecipeTypes=\"Pies,Test\" " +
    "Comments=\"Good\" Source=\"Aunt\" WebPage=\"https://example.com/pie\" CookbookID=\"7\"><RecipeIngredients><RecipeIngredient Quantity=\"2\" Unit=\"cups\" Ingredient=\"flour\"/>" +
    "<RecipeIngredient Quantity=\"\" Unit=\"\" Ingredient=\"salt\"/></RecipeIngredients><RecipeNutrition 1Bad-Name=\"x\" =\"y\"/>" +
    "<RecipeProcedures><RecipeProcedure><ProcedureText>Roll.</ProcedureText></RecipeProcedure><RecipeProcedure><ProcedureText>Bake.</ProcedureText></RecipeProcedure></RecipeProcedures>" +
    "<RecipeTip>Chill it.</RecipeTip><RecipeImage$extra>$image</RecipeImage></Recipe></Recipes><Cookbooks><Cookbook ID=\"7\" Name=\"My Cookbook\"/></Cookbooks></fdx>"

fun planToEat() = "\uFEFFTitle,Course,Cuisine,Main Ingredient,Description,Source,Url,Url Host,Prep Time,Cook Time,Total Time,Servings,Yield,Ingredients,Directions,Tags,Rating,Public Url,Photo Url,Private,Calories\r\n" +
    "Test Wrap,Lunch,Testish,Beans,Nice,Test Site,https://example.com/w,example.com,10 min,20 min,,4,,\"1 cup beans\n, pepper\nFor the sauce:\n2 tbsp \"\"hot\"\" sauce\",\"Mix.\nWrap.\",\"a, b\",4,,https://example.com/w.jpg,no,200\r\n" +
    "Second,,,,,,,,,,,,,1 egg,Boil.,,,,,,\r\n"

fun copyMeThatHtml(second: String = "") = """<html><body><div class="recipe"><img class="recipeImage" src="images/a.jpg"><div id="name">Test Curry</div>
        <a id="original_link" href="https://example.com/curry">Example Site</a><div id="description">Warm</div><span>Tags: </span><span class="recipeCategory">Spicy</span>
        <span id="ratingValue">4</span><div id="extra_info"><span id="starred">x</span></div><span id="recipeYield">Serves 4</span>
        <ul id="recipeIngredients"><li class="recipeIngredient_subheader">Paste</li><li class="recipeIngredient">2 chilies</li><li class="recipeIngredient_spacer"></li><li class="recipeIngredient">1 onion</li></ul>
        <ol id="recipeInstructions"><li class="instruction_subheader">Start</li><li class="instruction">Blend.</li><li class="instruction">Cook.</li></ol>
        <ul id="recipeNotes"><li class="recipeNote">Freeze it.</li></ul></div>
        <div class="recipe"><div id="name">Test Rice</div><ul id="recipeIngredients"><li class="recipeIngredient">1 cup rice</li></ul></div>$second</body></html>"""

fun copyMeThat() = zip("recipes.html" to copyMeThatHtml().toByteArray(), "images/a.jpg" to jpeg)

val plain = """Test Porridge

Serves: 2
Prep time: 5 minutes
Source: https://example.com/p

Ingredients:
- 1 cup oats
For the top:
- 2 tbsp honey

Method
1. Boil.
2. Serve.

Notes
Good cold.
"""

fun rkZip(): ByteArray {
    val photos = linkedMapOf(
        "images/11111111-aaaa-4bbb-8ccc-000000000001_0.jpg" to jpegOf(0xE0A030),
        "images/11111111-aaaa-4bbb-8ccc-000000000001_1.jpg" to jpegOf(0x40A040),
        "images/22222222-aaaa-4bbb-8ccc-000000000002_0.jpg" to jpegOf(0xA03020),
    )
    return zip(*(listOf("recipes.html" to rkHtml) + photos.toList()).toTypedArray())
}

fun spoil(zip: ByteArray, name: String): ByteArray {
    val s = String(zip, Charsets.ISO_8859_1)
    val at = s.indexOf(name) + name.length
    return zip.clone().also { for (i in at until at + 6) it[i] = -1 }
}

// ---- running ---------------------------------------------------------------------------------------------------------

private fun limitsJson(l: ImportLimits): JsonObject {
    val d = ImportLimits()
    return buildJsonObject {
        if (l.maxInflatedBytes != d.maxInflatedBytes) put("maxInflatedBytes", l.maxInflatedBytes)
        if (l.maxEntries != d.maxEntries) put("maxEntries", l.maxEntries)
        if (l.maxFileBytes != d.maxFileBytes) put("maxFileBytes", l.maxFileBytes)
        if (l.maxRecipes != d.maxRecipes) put("maxRecipes", l.maxRecipes)
        if (l.maxPaprikaEntryBytes != d.maxPaprikaEntryBytes) put("maxPaprikaEntryBytes", l.maxPaprikaEntryBytes)
        if (l.maxEntryBytes != d.maxEntryBytes) put("maxEntryBytes", l.maxEntryBytes)
        if (l.maxPhotoBytes != d.maxPhotoBytes) put("maxPhotoBytes", l.maxPhotoBytes)
        if (l.maxStagedBytes != d.maxStagedBytes) put("maxStagedBytes", l.maxStagedBytes)
        if (l.maxSeconds != d.maxSeconds) put("maxSeconds", l.maxSeconds)
    }
}

private fun recipeJson(r: ImportedRecipe, s: ImportSession): JsonObject = buildJsonObject {
    put("key", r.key)
    put("format", r.format.name)
    put("externalId", str(r.externalId))
    put("title", r.title)
    put("description", r.description)
    put("ingredients", JsonArray(r.ingredients.map { strs(listOf(it.text, it.section)) }))
    put("steps", JsonArray(r.steps.map { strs(listOf(it.text, it.section)) }))
    put("servings", int(r.servings))
    put("yieldText", str(r.yieldText))
    put("prepMinutes", int(r.prepMinutes))
    put("cookMinutes", int(r.cookMinutes))
    put("totalMinutes", int(r.totalMinutes))
    put("rating", int(r.rating))
    put("favorite", r.favorite)
    put("tags", strs(r.tags))
    put("notes", r.notes)
    put("sourceName", str(r.sourceName))
    put("sourceUrl", str(r.sourceUrl))
    put("photoLink", str(r.photoLink))
    put("photos", strs(r.photos.map { p -> sha1(s.photoBytes(p)) ?: "none" }))
    put("photoEntries", strs(r.photos.map { it.entry }))
    put("warnings", strs(r.warnings))
    put("needsReview", r.needsReview)
    put("recipeKeeperId", str(r.recipeKeeper?.recipeId))
    val m = ImportedRecipeMapper.toRecipe(r)
    put("mapped", buildJsonObject {
        put("sourceUrl", str(m.sourceUrl))
        put("sourceName", str(m.sourceName))
        put("tags", strs(m.tags))
        put("courses", strs(m.courses.map { it.name }))
        put("notes", m.notes)
        put("ingredients", JsonArray(m.ingredients.map { strs(listOf(it.raw, it.name, it.amount?.toString(), it.unit?.name, it.note, it.section)) }))
    })
}

private fun outcomeJson(o: ImportOutcome): JsonObject = when (o) {
    is ImportOutcome.Cancelled -> buildJsonObject { put("kind", "Cancelled") }
    is ImportOutcome.Refused -> buildJsonObject {
        put("kind", "Refused")
        put("reason", o.reason.name)
        put("detail", str(o.detail))
        put("canTreatAsText", o.canTreatAsText)
    }
    is ImportOutcome.Ready -> {
        val s = o.session
        try {
            buildJsonObject {
                put("kind", "Ready")
                put("format", s.format.name)
                put("certainty", s.certainty.name)
                put("headline", s.headline)
                put("chosen", s.chosen)
                put("needsReview", s.needsReview)
                put("photoCount", s.photoCount)
                put("warnings", strs(s.warnings))
                put("skipped", JsonArray(s.skipped.map { strs(listOf(it.name, it.reason)) }))
                put("alternatives", strs(s.alternatives.map { it.name }))
                put("recipes", JsonArray(s.recipes.map { recipeJson(it, s) }))
                val d = ImportDuplicates.find(s.recipes, emptyList())
                put("duplicates", buildJsonObject {
                    d.forEach { (k, v) -> put(k, "${if (v is ImportDuplicate.InBox) "InBox" else "InFile"}:${v.reason.name}") }
                })
            }
        } finally {
            s.close()
        }
    }
}

class Case(val name: String, val bytes: ByteArray, val display: String = "x.bin", val limits: ImportLimits = ImportLimits(), val treatAs: ImportFormat? = null)

fun main(args: Array<String>) {
    rkHtml = File(args[0]).readBytes()
    val outDir = File(args[1]).apply { mkdirs() }
    File(outDir, "jpeg_3366aa.jpg").writeBytes(jpeg)
    val work = File(outDir, "work-tmp").apply { mkdirs() }
    val cases = ArrayList<Case>()
    fun add(name: String, bytes: ByteArray, display: String = "x.bin", limits: ImportLimits = ImportLimits(), treatAs: ImportFormat? = null) {
        cases += Case(name, bytes, display, limits, treatAs)
    }
    fun addText(name: String, text: String, display: String = "x.txt") = add(name, text.toByteArray(), display)

    // Fixtures as the tests use them.
    add("rk-zip", rkZip())
    add("rk-html", rkHtml, "recipes.html")
    add("cmt-zip", copyMeThat(), "recipekeeper.zip")
    add("cmt-html", copyMeThatHtml().toByteArray())
    add("paprika-zip", paprika("Test Dish A", "Test Dish B"))
    add("paprika-one", gzip(paprikaJson("Alone").toByteArray()), "x.paprikarecipe")
    add("sage", recipeSage.toByteArray())
    add("jsonld", jsonLd.toByteArray())
    add("jsonld-html", "<html><head><script type='application/ld+json'>$jsonLd</script></head><body>x</body></html>".toByteArray(), "page.html")
    add("micro", ("<!doctype html><html><body>" + (1..2).joinToString("") {
        "<div itemscope itemtype='https://schema.org/Recipe'><h1 itemprop='name'>Micro $it</h1><span itemprop='recipeIngredient'>$it eggs</span><div itemprop='recipeInstructions'><p>Go.</p></div></div>"
    } + "</body></html>").toByteArray())
    add("tandoor", tandoor())
    add("tandoor-json", tandoorRecipe("Alone").toByteArray())
    add("mealie-export", mealieExport())
    val camel = mealieRecipe.replace("recipe_ingredient", "recipeIngredient").replace("recipe_instructions", "recipeInstructions").replace("org_url", "orgURL").replace("prep_time", "prepTime")
    add("mealie-camel", zip("recipes/a/a.json" to camel.toByteArray()))
    add("mealie-backup", mealieBackup())
    addText("mm-two", "Some mail header\n\n" + mealMaster() + mealMaster("Second"))
    addText("mm-headerless", mealMaster().lines().drop(2).joinToString("\n"))
    addText("mm-hyphens", "Title: thing\n-----------------\nnothing here")
    addText("mxp", mxp())
    addText("mxp-mixed", mxp() + "\n" + mealMaster())
    add("mx2", mx2.toByteArray(Charsets.ISO_8859_1), "x.mx2")
    add("mx2-zip", zip("a.mx2" to mx2.toByteArray()), "x.mz2")
    add("fdx", fdx().toByteArray(), "x.fdx")
    add("fdx-zip", zip("Data.xml" to fdx("", " FileName=\"C:\\pics\\PIE.JPG\"").toByteArray(), "Images/pie.jpg" to jpeg))
    add("finaldraft", "<?xml version='1.0'?><FinalDraft><Content/></FinalDraft>".toByteArray(), "x.fdx")
    add("plantoeat", planToEat().toByteArray())
    add("plantoeat-zip", zip("out.csv" to planToEat().toByteArray()))
    add("plantoeat-lower", planToEat().replace("Title", "title").toByteArray())
    addText("plain", plain)
    addText("plain-split", plain + "\n==========\n" + plain.replace("Porridge", "Mush"))
    addText("plain-signature", plain + "\n==========\nA signature")
    addText("plain-words", "Just some words\nabout a dinner")
    add("mm-as-plain", mealMaster().toByteArray(), treatAs = ImportFormat.PLAIN_TEXT)
    add("zip-text-junk", zip("__MACOSX/._a.txt" to ByteArray(9), "Mine/.DS_Store" to ByteArray(9), "Mine/a.txt" to plain.toByteArray(), "Mine/b.txt" to plain.toByteArray()))
    add("zip-paprika-junk", zip("__MACOSX/._x" to ByteArray(3), "Mine/a.paprikarecipe" to gzip(paprikaJson("A").toByteArray())))
    add("ambiguous", zip("a.paprikarecipe" to gzip(paprikaJson("A").toByteArray()), "recipes.html" to copyMeThatHtml().toByteArray()))
    add("paprika-three", paprika("Alpha", "Beta", "Gamma"))
    add("rk-raw-newlines", "<div class='recipe-details'><h2 itemprop='name'>Raw</h2><div itemprop='recipeIngredients'>1 egg\n2 cups milk</div><div itemprop='recipeDirections'>Mix\nCook</div></div>".toByteArray())

    // Refusals.
    add("empty", ByteArray(0))
    add("blank", "  \n ".toByteArray())
    add("jpeg", jpeg)
    add("pdf", "%PDF-1.7 hello".toByteArray())
    add("sqlite", "SQLite format 3\u0000 etc".toByteArray())
    add("docx", zip("[Content_Types].xml" to "<x/>".toByteArray(), "word/document.xml" to "<x/>".toByteArray()))
    add("lcb", zip("data.mdb" to ByteArray(50)), "x.lcb")
    add("mz2-binary", ByteArray(500) { (it * 7).toByte() }, "x.mz2")
    add("mz2-zip", zip("a.bin" to ByteArray(50)), "x.mz2")
    add("crb", ByteArray(500) { (it * 7).toByte() }, "x.crb")
    add("mastercook-mac", "{ Exported from MasterCook Mac }\n\nThing\n".toByteArray())
    add("binary", ByteArray(5000) { (it * 31).toByte() })
    add("json-hello", "{\"hello\":1}".toByteArray())
    add("json-empty-list", "[]".toByteArray())
    add("html-nothing", "<html><body><p>Nothing to eat</p></body></html>".toByteArray())
    add("zero-then-next", zip("database.json" to "{\"a\":1}".toByteArray(), "x.paprikarecipe" to gzip("{}".toByteArray()), "Data.xml" to "<fdx/>".toByteArray(), "a.txt" to mealMaster().toByteArray()))
    for ((i, bad) in listOf("../evil.txt", "a/../../evil", "/etc/x", "C:\\x.txt", "..\\x").withIndex()) {
        add("slip-$i", zip("a.paprikarecipe" to gzip(paprikaJson("A").toByteArray()), bad to ByteArray(3)))
    }
    add("inner-slip", zip("1.zip" to zip("../x" to ByteArray(2), "recipe.json" to tandoorRecipe("Bad").toByteArray()), "2.zip" to zip("recipe.json" to tandoorRecipe("Good").toByteArray())))
    add("dot-folder", zip("./" to ByteArray(0), "A.paprikarecipe" to gzip(paprikaJson("A").toByteArray()), "a.paprikarecipe" to gzip(paprikaJson("B").toByteArray())))
    add("limit-total", paprika("A", "B", "C"), limits = ImportLimits(maxInflatedBytes = 2500))
    add("limit-entries", paprika("A", "B", "C"), limits = ImportLimits(maxEntries = 2))
    add("limit-nested-entries", tandoor(), limits = ImportLimits(maxEntries = 3))
    add("limit-file", ByteArray(100) { 65 }, limits = ImportLimits(maxFileBytes = 50))
    val z = paprika("A", "B")
    add("truncated-zip", z.copyOf(z.size - 30))
    add("encrypted-zip", z.clone().also { it[6] = (it[6].toInt() or 1).toByte() })
    add("short-gzip", byteArrayOf(0x1F, 0x8B.toByte(), 8, 0, 1, 2))
    add("one-bad", zip("a.paprikarecipe" to gzip(paprikaJson("Good").toByteArray()), "Broken Pie.paprikarecipe" to gzip("{\"name\":\"x\",\"directions\":".toByteArray()), "c.paprikarecipe" to gzip(gzip(ByteArray(5)))))
    val big = paprikaJson("Big").replace("Made up.", String(CharArray(400_000) { 'a' + Random(it.toLong()).nextInt(26) }))
    add("oversized-paprika", zip("Big.paprikarecipe" to gzip(big.toByteArray()), "b.paprikarecipe" to gzip(paprikaJson("Small").toByteArray())), limits = ImportLimits(maxPaprikaEntryBytes = 100_000))
    val laughs = "<!DOCTYPE fdx [<!ENTITY a \"ha\"><!ENTITY b \"&a;&a;\">]><fdx><Recipe Name=\"&b;\"/></fdx>"
    add("laughs", laughs.toByteArray())
    add("xxe", "<?xml version='1.0'?><!DOCTYPE mx2 [<!ENTITY x SYSTEM \"file:///etc/passwd\">]><mx2><RcpE name=\"&x;\"><DirS><DirT>a</DirT></DirS></RcpE></mx2>".toByteArray())
    add("laughs-zip", zip("Data.xml" to laughs.toByteArray()))
    add("undeclared-entity", "<fdx><Recipe Name=\"a &x; b\"><RecipeIngredient Ingredient=\"salt\"/></Recipe></fdx>".toByteArray())
    add("xml-slip", zip("Data.xml" to fdx("", " FileName=\"../../secret.jpg\"").toByteArray()))
    add("truncated-json", ("[" + (1..3).joinToString(",") { "{\"@type\":\"Recipe\",\"name\":\"R$it\",\"recipeIngredient\":[\"1 egg\"]}" } + ",{\"@type\":\"Rec").toByteArray())
    add("recipe-count", ("{\"recipes\":[" + (1..60).joinToString(",") { "{\"@type\":\"Recipe\",\"name\":\"R$it\",\"recipeIngredient\":[\"1 egg\"]}" } + "]}").toByteArray(), limits = ImportLimits(maxRecipes = 50))
    add("forged-token", "[{\"@type\":\"Recipe\",\"name\":\"T\",\"image\":\"\uE000abc:0\",\"recipeIngredient\":[\"1 egg\"]}]".toByteArray())
    val text = plain.replace("honey", "cr\u00E8me ½")
    add("enc-utf8", text.toByteArray())
    add("enc-utf8-bom", byteArrayOf(0xEF.toByte(), 0xBB.toByte(), 0xBF.toByte()) + text.toByteArray())
    add("enc-utf16le-bom", byteArrayOf(0xFF.toByte(), 0xFE.toByte()) + text.toByteArray(Charsets.UTF_16LE))
    add("enc-utf16be-bom", byteArrayOf(0xFE.toByte(), 0xFF.toByte()) + text.toByteArray(Charsets.UTF_16BE))
    add("enc-utf16le", text.toByteArray(Charsets.UTF_16LE))
    add("enc-utf16be", text.toByteArray(Charsets.UTF_16BE))
    val cp = charset("windows-1252")
    add("enc-cp1252", text.toByteArray(cp))
    add("enc-bom-cp1252", byteArrayOf(0xEF.toByte(), 0xBB.toByte(), 0xBF.toByte()) + text.toByteArray(cp))
    add("enc-double-bom", byteArrayOf(0xEF.toByte(), 0xBB.toByte(), 0xBF.toByte(), 0xEF.toByte(), 0xBB.toByte(), 0xBF.toByte()) + text.toByteArray())
    add("enc-late-bad-byte", text.toByteArray(cp) + "x".repeat(100_000).toByteArray())
    for (cs in listOf("windows-1250", "windows-1251", "windows-1252", "windows-1253", "windows-1254", "windows-1255", "windows-1256", "windows-1257", "windows-1258",
        "iso-8859-2", "iso-8859-3", "iso-8859-4", "iso-8859-5", "iso-8859-6", "iso-8859-7", "iso-8859-8", "iso-8859-9", "iso-8859-13", "iso-8859-15", "iso-8859-1",
        "iso-8859-12", "windows-1259", "ISO-8859-16", "iso-8859-11", "iso-8859-10", "iso-8859-14")) {
        val head = "<?xml version=\"1.0\" encoding=\"$cs\"?>\n"
        add("declared-$cs", (head.toByteArray() + ByteArray(128) { (0x80 + it).toByte() }.let { hi -> "<mx2><RcpE name=\"".toByteArray() + hi + "\"><DirS><DirT>Go.</DirT></DirS></RcpE></mx2>".toByteArray() }))
    }
    add("hidden-chars", "[{\"@type\":\"Recipe\",\"name\":\"<script>alert(1)</script>Pie\u202E\u200B\\u0007 &lt;img src=x onerror=y&gt;\",\"recipeIngredient\":[\"1 <b>egg</b>\"],\"url\":\"javascript:alert(1)\",\"isBasedOn\":\"content://x/y\",\"image\":\"file:///sdcard/x.jpg\"}]".toByteArray())
    val header = planToEat().lines().first()
    add("csv-unclosed", "$header\nA,\"never closed ${"x\n".repeat(1000)}".toByteArray())
    add("csv-wide", "$header\n${",".repeat(5000)}\n".toByteArray())
    fun photoCase(name: String, photo: String) = add(name, gzip(paprikaJson("P", photo).toByteArray()))
    photoCase("photo-chunked", jpeg64.chunked(40).joinToString("\\n"))
    photoCase("photo-bang", "!!!!")
    photoCase("photo-svg", Base64.getEncoder().encodeToString("<svg xmlns='x'/>".toByteArray()))
    photoCase("photo-zeros", Base64.getEncoder().encodeToString(ByteArray(50)))
    photoCase("photo-svg-data", "data:image/svg+xml;utf8,<svg/>")
    val png = ByteArray(40).also { "\u0089PNG\r\n\u001A\n".toByteArray(Charsets.ISO_8859_1).copyInto(it); it[17] = 1; it[18] = 0x86.toByte(); it[21] = 1; it[22] = 0x86.toByte() }
    photoCase("photo-huge-png", Base64.getEncoder().encodeToString(png))
    photoCase("photo-unpadded", jpeg64.trimEnd('='))
    photoCase("photo-dangling", jpeg64.trimEnd('=') + "A")
    photoCase("photo-data-url", "data:image/jpeg;base64,$jpeg64")
    photoCase("photo-data-url-bad-head", "data:image/jpeg;charset=x,$jpeg64")
    photoCase("photo-after-padding", "$jpeg64====AAAA")
    photoCase("photo-space", jpeg64.chunked(10).joinToString(" "))

    // Review cases.
    val circle = """[{"@type":"Recipe","name":"Round","recipeIngredient":["1 egg"],"recipeInstructions":{"@id":"#a"}},
        {"@id":"#a","@type":"ItemList","itemListElement":[""" + List(300) { """{"@id":"#a"}""" }.joinToString(",") + """,{"@type":"HowToStep","text":"Stir."}]}]"""
    add("circle", """{"@graph":$circle}""".toByteArray())
    val levels = (0 until 5).joinToString(",") { l -> """{"@id":"#$l","@type":"ItemList","itemListElement":[""" + List(40) { """{"@id":"#${l + 1}"}""" }.joinToString(",") + "]}" }
    add("fan", """{"@graph":[{"@type":"Recipe","name":"Wide","recipeIngredient":["1 egg"],"recipeInstructions":{"@id":"#0"}},$levels,{"@id":"#5","@type":"HowToStep","text":"Go."}]}""".toByteArray())
    val two = "<div itemscope itemtype='https://schema.org/Recipe'>" + (1..2).joinToString("") {
        "<div itemscope itemtype='https://schema.org/Recipe'><h1 itemprop='name'>In $it</h1><span itemprop='recipeIngredient'>1 egg</span></div>"
    } + "</div>"
    add("nested-micro", "<html><body>$two</body></html>".toByteArray())
    add("time-limit", jsonLd.toByteArray(), limits = ImportLimits(maxSeconds = -1))
    val one = """{"@type":"Recipe","name":"R","recipeIngredient":[${List(500) { "\"a\"" }.joinToString(",")}]}"""
    add("short-lines-total", ("[" + List(12) { one }.joinToString(",") + "]").toByteArray())
    val sb = StringBuilder("<html><body>")
    repeat(40) { sb.append("<section><div class='recipe-details'><h2 itemprop='name'>R$it</h2><div itemprop='recipeIngredients'><p>1 egg</p></div></div>").append("<i>junk</i>".repeat(9)).append("</section>") }
    add("rk-sections", sb.toString().toByteArray())
    add("rk-nested-p", ("<div class='recipe-details'><h2 itemprop='name'>Nest</h2><div itemprop='recipeIngredients'>" + "<object><p>1 egg".repeat(20) + "x".repeat(2000) + "</div></div>").toByteArray())
    add("rk-nested-blocks", ("<html><body><div class='recipe-details'><h2 itemprop='name'>Outer</h2><div itemprop='recipeIngredients'><p>1 cup flour</p>" +
        "<div class='recipe-details'><h2 itemprop='name'>Inner</h2><div itemprop='recipeIngredients'><p>2 eggs</p></div></div><p>3 apples</p></div></div></body></html>").toByteArray())
    add("rk-unclosed", "<html><body><div class='recipe-details'><h2 itemprop='name'>Open</h2><div itemprop='recipeIngredients'><p>1 egg</div></body></html>more <p>2 eggs".toByteArray())
    add("rk-in-comment", "<html><body><!-- <div class='recipe-details'> --><div class=\"x recipe-details\"><h2 itemprop='name'>Real</h2><div itemprop='recipeIngredients'><script>var a='</div>';</script><p>1 egg</p></div></div></body></html>".toByteArray())
    add("mx2-long", ("<mx2><RcpE name=\"Long\"><DirS>" + ("<DirT>" + "word ".repeat(200) + "</DirT>").repeat(20) + "</DirS></RcpE></mx2>").toByteArray())
    for (side in listOf("readme.txt", "index.html", "x.xml", "x.csv")) {
        add("spoil-$side", spoil(zip("a.paprikarecipe" to gzip(paprikaJson("Good").toByteArray()), side to "some words that are long enough to be packed".toByteArray()), side))
    }
    add("big-side", zip("a.paprikarecipe" to gzip(paprikaJson("Good").toByteArray()), "log.txt" to ByteArray(300_000) { (it * 7 % 90 + 32).toByte() }), limits = ImportLimits(maxEntryBytes = 200_000))
    val laughs2 = "<!DOCTYPE a [<!ENTITY b \"c\">]><a/>".toByteArray()
    add("laughs-side", zip("a.paprikarecipe" to gzip(paprikaJson("Good").toByteArray()), "x.xml" to laughs2))
    add("laughs-alone", zip("x.xml" to laughs2))
    add("mm-zip-spoiled", spoil(zip("a.txt" to mealMaster().toByteArray(), "b.txt" to mealMaster("B").toByteArray()), "b.txt"))
    add("paprika-spoiled", spoil(zip("Good.paprikarecipe" to gzip(paprikaJson("Good").toByteArray()), "Bad.paprikarecipe" to gzip(paprikaJson("Bad").toByteArray()), "Odd.paprikarecipe" to "not gzip".toByteArray()), "Bad.paprikarecipe"))
    add("data-bin-spoiled", spoil(zip("Good.paprikarecipe" to gzip(paprikaJson("Good").toByteArray()), "data.bin" to "some words that are long enough to be packed".toByteArray()), "data.bin"))
    val rows = (1..20).joinToString("\r\n") { i -> "Dish $i,,,,,,,,,,,,,1 egg,Boil.,,,,,," }
    addText("csv-stray-quote", "$header\r\n$rows\r\nBad,\"never closed\r\n$rows\r\n")
    add("csv-zip-stray", zip("a.csv" to "$header\r\n$rows\r\nBad,\"never closed\r\n".toByteArray(), "b.csv" to "$header\r\nLast,,,,,,,,,,,,,1 egg,Boil.,,,,,,\r\n".toByteArray()))
    add("colon-name", zip("B: my soup.paprikarecipe" to gzip(paprikaJson("Soup").toByteArray())))
    fun pap(ingredients: String = "1 egg", directions: String = "Mix.", extra: String = "") = gzip("""{"uid":"u","name":"N","ingredients":"$ingredients","directions":"$directions"$extra}""".toByteArray())
    val times = listOf("1/2 hour", "1 1/2 hours", "½ hour", "1½ hrs", "1 hr 30", "1h30m", "1 hour, 15 minutes", "1 hr and 5 min.", "0.5 h", "45", "45 min", "PT1H15M", "1:30", "¼ hour", "90 minutes",
        "1-2 hours", "30-40 min", "1 day 2 hours", "2 hours plus overnight", "overnight", "1 hour 1/2", "about 2 hours", "1/0 hour", "NaN", "1e3", "2 hours 90", "45 min / 1 hour",
        "0", "0:00", "PT0M", "00:45:00", "100:00", "2400:00", "999:59", "1 day", "3 days", "PT", "P1D", "PT1.5H", "1.5 hours", "  2 hours  ", "2 HOURS", "1 hr. 15 min.", "1 h 15 m")
    for ((i, t) in times.withIndex()) add("time-$i", pap(extra = ""","cook_time":"$t""""))
    val servings = listOf("Makes 2 loaves (serves 8)", "1 (9-inch) pie, 8 servings", "Serves 4 to 6 people", "4-6", "4 - 6 servings", "serves about 10",
        "12 large servings", "Makes 24 cookies", "2 (9-inch) pies", "serves a crowd", "Serving size 1 cup", "Serves 1/2", "Serves 4", "6", "0", "1", "1000", "999", "4.0", "4.5", "~4", "4+", "4 or 5", "4 – 6", "Servings: 8", "8 portions", "serves 0")
    for ((i, t) in servings.withIndex()) add("servings-$i", pap(extra = ""","servings":"$t""""))
    val ratings = listOf("4", "4.5", "0", "-1", "6", "NaN", "1e0", "0x1p2", "4d", "3f", " 3 ", "10/10", "5.0", "2.5", "Infinity", "0.4", "0.5")
    for ((i, t) in ratings.withIndex()) add("rating-$i", pap(extra = ""","rating":"$t""""))
    add("headings-1", pap("Cake:\\nDry ingredients:\\n2 cups flour\\nWet:\\n1 egg"))
    add("headings-2", pap("1 egg\\nCake:\\nIcing:"))
    add("headings-3", pap("2 cups flour\\nSALT\\nPEPPER\\nBBQ SAUCE\\n1 egg"))
    val long = "A".repeat(50) + " b:"
    add("headings-4", pap("$long\\n$long\\n$long\\n1 egg"))
    add("headings-5", pap(directions = "TOPPING\\nMix it.\\nCRUST\\nRoll it.\\nBake."))
    add("headings-6", pap(directions = "Mix it.\\nBAKE\\nSERVE\\nNOW"))
    addText("headings-plain", "Dish\nIngredients\n1 cup flour\n2 cups milk\nMSG\n1 egg\nMethod\nMix.\n")
    add("headings-sage", """{"recipes":[{"@type":"Recipe","name":"T","recipeIngredient":["1 c"],"recipeInstructions":[{"@type":"HowToSection","name":"Cake"},{"@type":"HowToSection","name":"Dry"},{"@type":"HowToStep","text":"Mix."}]}]}""".toByteArray())
    add("steps-amounts", pap(directions = "10 - 12 minutes at 350\\n4 - 5 cups stock\\n1. Mix.\\n2) Bake.\\nStep 3: Rest.\\nStep 4 - Eat.\\n1.5 hours later"))
    add("steps-one-line", pap(directions = "1. Mix it. 2. Bake it. 3. Eat it."))
    add("lt-ingredient", pap("1 egg <large or x-large> beaten"))
    add("mx2-lt", "<mx2><RcpE name=\"A\"><IngR name=\"egg\" unit=\"\" qty=\"1\"/><DirS><DirT>Cook if temp <b and stir. Heat <until x</DirT><DirT>Serve <b>hot</b>.</DirT></DirS></RcpE></mx2>".toByteArray())
    add("mx2-half", (mx2.substringBefore("<RcpE name=\"Second\"").substringBefore("Bake it.") + "Bake").toByteArray())
    add("mx2-comment", "<mx2><RcpE name=\"A\"><DirS><DirT>Go.</DirT></DirS></RcpE><!-- <RcpE name=\"B\"><DirS><DirT>Go.</DirT></DirS></RcpE></mx2>".toByteArray())
    add("fdx-half", fdx().substringBefore("Bake.").toByteArray())
    addText("prose-mm", "----- Meal-Master was a program\nI liked it.\nTitle: of my story\nOnce I cooked.\n")
    addText("lt-words", "<3 Grandma cake\nIngredients\n1 egg\nMethod\nMix.")
    addText("mxp-joined", mxp().replace("peaches -- sliced", "a very long name of some peaches here").replace("     1/2  teaspoon      salt", "                        Salt and pepper"))
    add("mixed-markers", gzip("""{"uid":"a/b#c","name":"Marked","ingredients":"1 egg","source_url":"https://example.com/x#frag"}""".toByteArray()))
    add("plain-facts", ("My Dish\nServes: 4\nYield: 2 loaves\nPrep: 10 min\nCook time: 1 hour\nTotal: overnight\nSource: Grandma\nURL: https://example.com/d\n" +
        "Tags: a, b; c\nRating: 4\nIngredients\n• 1 egg\n– 2 cups milk\nDirections\n1. Mix. 2. Bake.\nTips\nEat warm.\n").toByteArray())
    add("plain-formfeed", (plain + "\u000C" + plain.replace("Porridge", "Gruel")).toByteArray())
    add("plain-long-title", ("A".repeat(150) + "\nsome words\n").toByteArray())
    add("plain-title-label", "Title: Labelled\nIngredients\n1 egg\nMethod\nGo.\n".toByteArray(), "named.txt")
    add("plain-no-title", "###\nIngredients\n1 egg\nMethod\nGo.\n".toByteArray(), "named file.txt")

    // Mangled copies, as nothingCrashesOnMangledFiles makes them (fewer per fixture).
    val rnd = Random(42)
    val all = listOf(
        "paprika" to paprika("A", "B"), "sage" to recipeSage.toByteArray(), "jsonld" to jsonLd.toByteArray(), "tandoor" to tandoor(), "mealie" to mealieExport(),
        "backup" to mealieBackup(), "mm" to mealMaster().toByteArray(), "mxp" to mxp().toByteArray(), "mx2" to mx2.toByteArray(), "fdx" to fdx().toByteArray(),
        "pte" to planToEat().toByteArray(), "cmt" to copyMeThat(), "cmt-html" to copyMeThatHtml().toByteArray(), "plain" to plain.toByteArray(), "gz" to gzip(paprikaJson("x").toByteArray()),
    )
    for ((n, good) in all) repeat(8) { k ->
        val b = if (rnd.nextBoolean()) good.copyOf(1 + rnd.nextInt(good.size)) else good.clone()
        repeat(rnd.nextInt(8)) { b[rnd.nextInt(b.size)] = rnd.nextInt(256).toByte() }
        add("mangled-$n-$k", b)
    }

    val out = buildJsonObject {
        put("jpeg64", jpeg64)
        put("gzipHello", b64(gzip("hello".toByteArray())))
        // JDK 21's single-byte decoders (REPLACE: unmappable -> U+FFFD), for the charsets TextSource.declared can pick.
        put("charsetTables", buildJsonObject {
            val names = listOf("ISO-8859-1", "windows-1250", "windows-1251", "windows-1252", "windows-1253", "windows-1254", "windows-1255",
                "windows-1256", "windows-1257", "windows-1258", "ISO-8859-2", "ISO-8859-3", "ISO-8859-4", "ISO-8859-5", "ISO-8859-6",
                "ISO-8859-7", "ISO-8859-8", "ISO-8859-9", "ISO-8859-11", "ISO-8859-13", "ISO-8859-15", "ISO-8859-16")
            for (n in names) {
                val cs = runCatching { java.nio.charset.Charset.forName(n) }.getOrNull() ?: continue
                put(n, buildJsonObject {
                    put("canonical", cs.name())
                    put("chars", JsonArray((0 until 256).map { b -> JsonPrimitive(String(byteArrayOf(b.toByte()), cs).let { if (it.length == 1) it[0].code else -1 }) }))
                })
            }
            for (n in listOf("iso-8859-10", "iso-8859-12", "iso-8859-14", "windows-1259", "iso-8859-11")) put("forName:$n", runCatching { java.nio.charset.Charset.forName(n).name() }.getOrNull() ?: "none")
        })
        put("zipHello", b64(zip("a.txt" to "hello".toByteArray(), "b/" to ByteArray(0))))
        put("javaRandom", buildJsonObject {
            val r = Random(42)
            put("booleans", JsonArray(List(20) { JsonPrimitive(r.nextBoolean()) }))
            put("ints", JsonArray(List(20) { JsonPrimitive(r.nextInt(1000 + it * 977)) }))
            put("bytes", b64(ByteArray(37).also(r::nextBytes)))
            put("seeded26", JsonArray(List(20) { JsonPrimitive(Random(it.toLong()).nextInt(26)) }))
            put("int256", JsonArray(List(20) { JsonPrimitive(r.nextInt(256)) }))
        })
        put("cases", buildJsonArray {
            for (c in cases) {
                val f = File(work, "in.bin").apply { writeBytes(c.bytes) }
                val dir = File(work, "w").apply { mkdirs() }
                val o = RecipeFileImporter(c.limits).open(f, c.display, dir, c.treatAs)
                add(buildJsonObject {
                    put("name", c.name)
                    put("input", b64(c.bytes))
                    put("display", c.display)
                    put("limits", limitsJson(c.limits))
                    put("treatAs", str(c.treatAs?.name))
                    put("outcome", outcomeJson(o))
                })
            }
        })
        // Small helpers, string by string.
        val texts = listOf(
            "a&#x202E;cod&#8203;b&#x2066;", "a\u00ADb", "a&shy;b", "a\u200Cb \uD83D\uDC68\u200D\uD83C\uDF73", "a\uDC00b\uD800", "abc\uD83D\uDE00", "a\uD83D\uDE00",
            "<b>bold</b> &amp; plain", "  spaced   out  ", "tab\there", "line\nbreak", "\u0007bell\u007F\u0085x", "&#0;&#x110000;&#xD800;", "a &x; b", "1 < 2 > 0",
            "\uFEFFbom", "\u2066iso\u2069", "x".repeat(50), "é".repeat(30), "<script>alert(1)</script>Pie", "&lt;img src=x onerror=y&gt;", "&#x3C;b&#x3E;x&#x3C;/b&#x3E;",
        )
        put("txt", JsonArray(texts.map { t ->
            buildJsonObject {
                put("input", t)
                put("line", Txt.line(t, 100))
                put("line5", Txt.line(t, 5))
                put("lines", strs(Txt.lines(t, 1000)))
                put("strip", Txt.strip(t))
                put("cut4", Txt.cut(t, 4))
            }
        }))
        val links = listOf("https://example.com/a", "file:///x", "content://x/y", "intent://x", "javascript:x", "ftp://x/y", "https://user:pw@evil/", "data:image/png;base64,xx",
            "https://", "http://a b", "HTTP://EXAMPLE.COM/A?b=c#d", "https://example.com/" + "a".repeat(2000), "http://x.y", "https://exa mple.com", "https://例え.jp/パス",
            " https://example.com/trim ", "https://example.com/a\u0001", "https://[::1]/x", "https://example.com:99999/", "https://a@b@c/", "http://x/@y")
        put("links", JsonArray(links.map { l -> buildJsonObject { put("input", l); put("link", str(Txt.link(l))) } }))
        val numbers = listOf("8.0", "8.00", "8", "8.5", "1234567890.0", "123456789.0", "0.0", ".0", "8.", " 8.0 ", "-8.0", "8.000000000000000000000", "8.0000000000000000000000", "٨.0")
        put("numbers", JsonArray(numbers.map { n -> buildJsonObject { put("input", n); put("number", Txt.number(n)) } }))
        fun heic(w: Int, h: Int): ByteArray = ByteArray(200).also { b ->
            "ftypheic".toByteArray().copyInto(b, 4)
            "ispe".toByteArray().copyInto(b, 60)
            for (i in 0..3) { b[68 + i] = (w shr (24 - 8 * i)).toByte(); b[72 + i] = (h shr (24 - 8 * i)).toByte() }
        }
        val images = listOf(jpeg, heic(4000, 3000), heic(60_000, 60_000), heic(-1, -1), png, gzip(ByteArray(10)), "GIF89a\u0010\u0000\u0010\u0000xxxxxx".toByteArray(Charsets.ISO_8859_1),
            "RIFF\u0000\u0000\u0000\u0000WEBPVP8X\u0000\u0000\u0000\u0000\u0000\u0000\u0000\u00ff\u0001\u0000\u00ff\u0001\u0000".toByteArray(Charsets.ISO_8859_1),
            "RIFF\u0000\u0000\u0000\u0000WEBPVP8L\u0000\u0000\u0000\u0000\u002f\u00ff\u00ff\u00ff\u00ff\u0000".toByteArray(Charsets.ISO_8859_1),
            jpeg.copyOf(20), jpeg.copyOf(12), ByteArray(12), "\u0089PNG\r\n\u001A\n\u0000\u0000\u0000\rIHDR\u0000\u0000\u0010\u0000\u0000\u0000\u0010\u0000".toByteArray(Charsets.ISO_8859_1))
        put("images", JsonArray(images.map { b -> buildJsonObject { put("input", b64(b)); put("isImage", ImageSniff.isImage(b)); put("acceptable", ImageSniff.acceptable(b, 50_000_000)) } }))
    }
    File(outDir, "importer_file_parity.json").writeText(out.toString())
    work.deleteRecursively()
    println("cases: ${cases.size}")
}
