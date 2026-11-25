// Phase 4 (part 1) wire-format probe. Runs the real :domain models and kotlinx-serialization-json 1.13.0 over
// corpus.json and records what the Kotlin app puts in (and reads back from) Firestore, for
// test/services/sync/sync_wire_parity_test.dart.
//
// SyncMappers.kt and FirestoreFieldSync.kt live in :core (Android, Room, Firebase), so they cannot be compiled on the
// JVM here. Their bodies are a few lines over :domain + kotlinx, copied below VERBATIM from the frozen tree
// (SyncMappers.kt:72-80, 116-127, 130-136; FirestoreFieldSync.kt:154-164) and compiled against the real domain
// classes (harness/out), so every model encoding, decoding, default, enum and number below is the real Kotlin code's.
//
// Compile (kotlinc 2.4.21 embeddable + the serialization plugin, as harness/README in tools/parity describes):
//   java -Xmx1g -cp <harness/cp_comp.txt> org.jetbrains.kotlin.cli.jvm.K2JVMCompiler @args.txt
// Run:
//   java -Xmx512m -cp <libs.txt>;<harness/out>;out wireprobe.WireProbeKt corpus.json sync_wire_parity.json
package wireprobe

import digital.bluegrass.coquina.domain.model.GroceryItem
import digital.bluegrass.coquina.domain.model.PantryItem
import digital.bluegrass.coquina.domain.model.PlanEntry
import digital.bluegrass.coquina.domain.model.Recipe
import kotlinx.serialization.KSerializer
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import java.io.File

// ---- Repositories.kt:38
val RecipeJson = Json { ignoreUnknownKeys = true; encodeDefaults = false }

// ---- SyncMappers.kt (verbatim bodies)
const val SORT_ORDER = "sortOrder"
private val FullJson = Json { ignoreUnknownKeys = true; encodeDefaults = true }
private fun <T> fieldsOf(serializer: KSerializer<T>, value: T): Map<String, JsonElement> =
    FullJson.encodeToJsonElement(serializer, value).jsonObject - "id"
fun recipeFields(r: Recipe) = fieldsOf(Recipe.serializer(), r)
fun pantryFields(p: PantryItem) = fieldsOf(PantryItem.serializer(), p)
fun planFields(p: PlanEntry) = fieldsOf(PlanEntry.serializer(), p)
fun groceryFields(g: GroceryItem, sortOrder: Int) = fieldsOf(GroceryItem.serializer(), g) + (SORT_ORDER to JsonPrimitive(sortOrder))
const val DELETED = "isDeleted" // FieldMerge.DELETED
fun <T> decode(serializer: KSerializer<T>, id: String, fields: Map<String, JsonElement>): T? = runCatching {
    val obj = JsonObject(fields - DELETED + ("id" to JsonPrimitive(id)))
    RecipeJson.decodeFromJsonElement(serializer, obj)
}.getOrNull()
fun decodePantry(id: String, fields: Map<String, JsonElement>): PantryItem? =
    decode(PantryItem.serializer(), id, fields)?.reconciled()
fun normalize(c: String, id: String, fields: Map<String, JsonElement>): Map<String, JsonElement>? = when (c) {
    "recipe" -> decode(Recipe.serializer(), id, fields)?.let(::recipeFields)
    "pantry" -> decodePantry(id, fields)?.let(::pantryFields)
    "plan" -> decode(PlanEntry.serializer(), id, fields)?.let(::planFields)
    "grocery" -> decode(GroceryItem.serializer(), id, fields)
        ?.let { groceryFields(it, (fields[SORT_ORDER] as? JsonPrimitive)?.intOrNull ?: 0) }
    else -> error("kind $c")
}

// ---- FirestoreFieldSync.kt:154-164 (verbatim), plus a type tag for the fixture
fun toFirestoreValue(e: JsonElement): Any? = when (e) {
    JsonNull -> null
    is JsonPrimitive -> when {
        e.isString -> e.content
        e.booleanOrNull != null -> e.booleanOrNull
        e.longOrNull != null -> e.longOrNull
        else -> e.doubleOrNull ?: e.content
    }
    is JsonArray -> e.map { toFirestoreValue(it) }
    is JsonObject -> e.mapValues { toFirestoreValue(it.value) }
}

fun tag(v: Any?): JsonObject = when (v) {
    null -> JsonObject(mapOf("type" to JsonPrimitive("null")))
    is String -> JsonObject(mapOf("type" to JsonPrimitive("string"), "value" to JsonPrimitive(v)))
    is Boolean -> JsonObject(mapOf("type" to JsonPrimitive("bool"), "value" to JsonPrimitive(v.toString())))
    is Long -> JsonObject(mapOf("type" to JsonPrimitive("long"), "value" to JsonPrimitive(v.toString())))
    is Double -> JsonObject(mapOf("type" to JsonPrimitive("double"), "value" to JsonPrimitive(v.toString())))
    else -> error("unexpected ${v::class}")
}

fun main(args: Array<String>) {
    val corpus = Json.parseToJsonElement(File(args[0]).readText()).jsonObject
    val docs = corpus["docs"]!!.jsonArray.map { d ->
        val o = d.jsonObject
        val kind = o["kind"]!!.jsonPrimitive.content
        val id = o["id"]!!.jsonPrimitive.content
        val fields = o["fields"]!!.jsonObject.toMap()
        val normalized = normalize(kind, id, fields)
        JsonObject(
            mapOf(
                "name" to o["name"]!!,
                "kind" to JsonPrimitive(kind),
                "id" to JsonPrimitive(id),
                // The field map exactly as kotlinx prints it (key order included), as the input text was parsed by
                // kotlinx: the Dart test parses the SAME text (fieldsText) so number literals match.
                "fieldsText" to JsonPrimitive(JsonObject(fields).toString()),
                "normalized" to (normalized?.let { JsonPrimitive(JsonObject(it).toString()) } ?: JsonNull),
                // Whole-row / new-object upload of a recipe never carries photoRef (SyncOutboxWriter.kt:74).
                "newObjectUpload" to (normalized?.takeIf { kind == "recipe" }?.let { JsonPrimitive(JsonObject(it - "photoRef").toString()) } ?: JsonNull),
                // What Firestore would store for each top-level field: Kotlin's value type per field.
                "firestoreTypes" to (normalized?.let { n -> JsonObject(n.mapValues { (_, v) -> typeTree(toFirestoreValue(v)) }) } ?: JsonNull),
            ),
        )
    }
    val literals = corpus["literals"]!!.jsonArray.map { l ->
        val text = l.jsonPrimitive.content
        JsonObject(mapOf("text" to JsonPrimitive(text), "firestore" to tag(toFirestoreValue(Json.parseToJsonElement(text)))))
    }
    val out = JsonObject(
        mapOf(
            "_about" to JsonPrimitive(
                "Recorded by tools/parity/port-harnesses/firebase/WireProbe.kt from the real :domain models (frozen Kotlin " +
                    "0.2.13) with kotlinx-serialization-json 1.13.0, kotlinc 2.4.21, JDK 21. Do not edit by hand.",
            ),
            "docs" to JsonArray(docs),
            "literals" to JsonArray(literals),
        ),
    )
    File(args[1]).writeText(out.toString())
    println("docs=${docs.size} literals=${literals.size}")
}

/** A nested type tree: "long", "double", "string", "bool", "null", [..] or {..}. */
fun typeTree(v: Any?): JsonElement = when (v) {
    null -> JsonPrimitive("null")
    is String -> JsonPrimitive("string")
    is Boolean -> JsonPrimitive("bool")
    is Long -> JsonPrimitive("long")
    is Double -> JsonPrimitive("double")
    is List<*> -> JsonArray(v.map { typeTree(it) })
    is Map<*, *> -> JsonObject(v.entries.associate { (k, x) -> k.toString() to typeTree(x) })
    else -> error("unexpected ${v::class}")
}
