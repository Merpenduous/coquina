// Phase 4 (part 2) wire-format probe. Runs the real :domain models (Group, GroupMember, GroupRecipe, Recipe,
// SessionRecipe, ProgressUpdate, PhotoRefs, StepLinker) and kotlinx-serialization-json 1.13.0, and records the documents
// and payloads the Kotlin app sends to Firestore, Storage and the Functions, for
// test/services/wire/part2_wire_parity_test.dart.
//
// GroupDocs.kt, FirestoreGroupsRemote.kt (GroupRemovalWrites), CookTogetherDocs.kt, PhotoBackup.kt (hashOf, the cook doc
// fields), AiBackedRecipeAi.kt (simplifyPayload, parseSteps) and FunctionsAiGateway.kt (serverKind, the aiRequest data
// map, AiResponses) live in :core (Android, Firebase), so their few lines are copied below VERBATIM from the frozen tree
// and compiled against the real domain classes (harness/out). com.google.firebase.Timestamp and FieldValue are stood in
// by two tiny classes (Timestamp keeps Date millis, FieldValue names its operation): the probe records WHICH value
// goes in each field, not how the SDK encodes it.
//
// Compile: java -Xmx1g -cp <harness/cp_comp.txt> org.jetbrains.kotlin.cli.jvm.K2JVMCompiler @args2.txt
// Run:     java -Xmx512m -cp <harness/libs.txt>;<harness/out>;out2 wireprobe2.WireProbe2Kt part2_wire_parity.json
package wireprobe2

import digital.bluegrass.coquina.domain.AiKind
import digital.bluegrass.coquina.domain.AiQuota
import digital.bluegrass.coquina.domain.AiResult
import digital.bluegrass.coquina.domain.EntitlementSource
import digital.bluegrass.coquina.domain.PhotoRefs
import digital.bluegrass.coquina.domain.cooktogether.CookSessionStatus
import digital.bluegrass.coquina.domain.cooktogether.ProgressUpdate
import digital.bluegrass.coquina.domain.cooktogether.SessionRecipe
import digital.bluegrass.coquina.domain.groups.Group
import digital.bluegrass.coquina.domain.groups.GroupMember
import digital.bluegrass.coquina.domain.groups.GroupRecipe
import digital.bluegrass.coquina.domain.groups.GroupRole
import digital.bluegrass.coquina.domain.model.Ingredient
import digital.bluegrass.coquina.domain.model.MY_BOX
import digital.bluegrass.coquina.domain.model.Recipe
import digital.bluegrass.coquina.domain.model.Step
import kotlinx.serialization.KSerializer
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import java.io.File
import java.security.MessageDigest
import java.time.LocalDate
import java.util.Date

// ---- stand-ins for the Firebase SDK classes
class Timestamp(val date: Date) { fun toDate() = date }
class FieldValue(val op: String, val args: List<Any?> = emptyList()) {
    companion object {
        fun delete() = FieldValue("delete")
        fun arrayRemove(vararg a: Any?) = FieldValue("arrayRemove", a.toList())
        fun arrayUnion(vararg a: Any?) = FieldValue("arrayUnion", a.toList())
    }
}

// ---- Repositories.kt:38 + SyncMappers.kt (verbatim, as WireProbe.kt)
val RecipeJson = Json { ignoreUnknownKeys = true; encodeDefaults = false }
private val FullJson = Json { ignoreUnknownKeys = true; encodeDefaults = true }
private fun <T> fieldsOf(serializer: KSerializer<T>, value: T): Map<String, JsonElement> =
    FullJson.encodeToJsonElement(serializer, value).jsonObject - "id"
fun recipeFields(r: Recipe) = fieldsOf(Recipe.serializer(), r)
const val PHOTO_REF = "photoRef"
const val DELETED = "isDeleted"
fun <T> decode(serializer: KSerializer<T>, id: String, fields: Map<String, JsonElement>): T? = runCatching {
    val obj = JsonObject(fields - DELETED + ("id" to JsonPrimitive(id)))
    RecipeJson.decodeFromJsonElement(serializer, obj)
}.getOrNull()

// ---- GroupDocs.kt (verbatim bodies)
const val OWNER_UID = "ownerUid"
const val OWNER_NAME = "ownerName"
const val SHARED_AT = "sharedAt"
const val STARS = "stars"
const val AT = "at"
fun groupData(group: Group, creator: GroupMember, createdAt: Any): Map<String, Any?> = mapOf(
    "name" to group.name,
    OWNER_UID to group.ownerUid,
    "members" to mapOf(creator.uid to memberData(creator.copy(role = GroupRole.OWNER))),
    "memberUids" to listOf(creator.uid),
    "inviteCode" to group.inviteCode,
    "inviteExpiresAt" to group.inviteExpiresAt?.let { Timestamp(Date(it)) },
    "createdAt" to createdAt,
)
fun memberData(m: GroupMember): Map<String, Any?> = mapOf(
    "name" to m.name,
    "photoUrl" to m.photoUrl,
    "role" to if (m.role == GroupRole.OWNER) "owner" else "member",
    "joinedAt" to Timestamp(Date(m.joinedAt)),
)
fun inviteData(groupId: String, createdBy: String, expiresAt: Long, createdAt: Any): Map<String, Any?> = mapOf(
    "groupId" to groupId,
    "createdBy" to createdBy,
    "expiresAt" to Timestamp(Date(expiresAt)),
    "createdAt" to createdAt,
)
fun forGroup(r: Recipe): Recipe = r.copy(
    favorite = false,
    rating = null,
    notes = "",
    cookedCount = 0,
    boxId = MY_BOX,
    photoRef = null,
    photo = r.photo?.takeIf { it.startsWith("https://") || it.startsWith("http://") },
)
fun shareFields(gr: GroupRecipe): Map<String, JsonElement> =
    recipeFields(forGroup(gr.recipe)) - PHOTO_REF + mapOf(
        OWNER_UID to JsonPrimitive(gr.ownerUid),
        OWNER_NAME to (gr.ownerName?.let(::JsonPrimitive) ?: JsonPrimitive("")),
        SHARED_AT to JsonPrimitive(gr.sharedAt),
        DELETED to JsonPrimitive(false),
    )
fun voteFields(stars: Int, at: Long): Map<String, JsonElement> = mapOf(STARS to JsonPrimitive(stars), AT to JsonPrimitive(at))
fun parseRecipe(groupId: String, id: String, fields: Map<String, JsonElement>, votes: Map<String, Int>): GroupRecipe? {
    if ((fields[DELETED] as? JsonPrimitive)?.booleanOrNull == true) return null
    val owner = (fields[OWNER_UID] as? JsonPrimitive)?.contentOrNull ?: return null
    val recipe = decode(Recipe.serializer(), id, fields - OWNER_UID - OWNER_NAME - SHARED_AT) ?: return null
    return GroupRecipe(
        groupId = groupId,
        recipe = recipe.copy(boxId = groupId, photoRef = null),
        ownerUid = owner,
        ownerName = (fields[OWNER_NAME] as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotBlank() },
        sharedAt = (fields[SHARED_AT] as? JsonPrimitive)?.longOrNull ?: 0L,
        votes = votes,
    )
}

// ---- FirestoreGroupsRemote.kt GroupRemovalWrites (verbatim)
fun leaveUpdate(uid: String): Map<String, Any> =
    mapOf("members.$uid" to FieldValue.delete(), "memberUids" to FieldValue.arrayRemove(uid))
fun removalUpdate(uid: String, newCode: String, expiresAt: Long): Map<String, Any> = leaveUpdate(uid) + mapOf(
    "removedUids" to FieldValue.arrayUnion(uid),
    "inviteCode" to newCode,
    "inviteExpiresAt" to Timestamp(Date(expiresAt)),
)

// ---- CookTogetherDocs.kt (verbatim bodies)
fun sessionData(recipeId: String, recipe: SessionRecipe, hostUid: String, hostName: String, endsAt: Long, serverTime: Any): Map<String, Any?> = mapOf(
    "recipeId" to recipeId,
    "recipe" to recipeData(recipe),
    "hostUid" to hostUid,
    "hostName" to hostName,
    "startedAt" to serverTime,
    "endsAt" to Timestamp(Date(endsAt)),
    "status" to CookSessionStatus.OPEN.wire,
)
fun recipeData(r: SessionRecipe): Map<String, Any?> = mapOf(
    "title" to r.title,
    "servings" to r.servings?.toLong(),
    "ingredients" to r.ingredients,
    "steps" to r.steps,
)
fun progressData(u: ProgressUpdate, serverTime: Any): Map<String, Any?> {
    val b = u.bounded()
    return mapOf(
        "name" to b.name,
        "step" to b.step.toLong(),
        "totalSteps" to b.totalSteps.toLong(),
        "done" to b.done,
        "updatedAt" to serverTime,
    )
}

// ---- PhotoBackup.kt:419-420 hashOf + record()'s cook doc map (verbatim)
fun hashOf(bytes: ByteArray): String =
    MessageDigest.getInstance("SHA-256").digest(bytes).take(16).joinToString("") { "%02x".format(it) }
fun cookFields(recipeId: String, cookedAt: Long, rating: Int?, note: String?, ref: String): Map<String, JsonElement> = mapOf(
    "recipeId" to JsonPrimitive(recipeId), "cookedAt" to JsonPrimitive(cookedAt),
    "rating" to (rating?.let { JsonPrimitive(it) } ?: JsonNull), "note" to (note?.let { JsonPrimitive(it) } ?: JsonNull),
    "photoRef" to JsonPrimitive(ref),
)

// ---- AiBackedRecipeAi.kt (verbatim)
fun simplifyPayload(recipe: Recipe): String = buildJsonObject {
    put("title", recipe.title)
    putJsonArray("ingredients") { recipe.ingredients.forEach { add(JsonPrimitive(it.raw.ifBlank { it.name })) } }
    putJsonArray("steps") { recipe.steps.forEach { add(JsonPrimitive(it.text)) } }
}.toString()
private val aiJson = Json { ignoreUnknownKeys = true }
fun parseSteps(text: String): List<Step>? {
    val obj = runCatching { aiJson.parseToJsonElement(text) as? JsonObject }.getOrNull() ?: return null
    if ((obj["stub"] as? JsonPrimitive)?.booleanOrNull == true) return null
    val arr = obj["steps"] as? JsonArray ?: return null
    val steps = arr.mapNotNull { el ->
        when (el) {
            is JsonPrimitive -> el.contentOrNull?.trim()?.takeIf { it.isNotEmpty() }?.let { Step(text = it) }
            is JsonObject -> {
                val t = (el["text"] as? JsonPrimitive)?.contentOrNull?.trim()
                if (t.isNullOrEmpty()) null
                else Step(text = t, detail = (el["detail"] as? JsonPrimitive)?.contentOrNull?.trim()?.takeIf { it.isNotEmpty() })
            }
            else -> null
        }
    }
    return steps.takeIf { it.isNotEmpty() }
}

// ---- FunctionsAiGateway.kt (verbatim)
fun serverKind(kind: AiKind): String = when (kind) {
    AiKind.CLEAN_UP -> "cleanup"
    AiKind.SIMPLIFY -> "simplify"
    AiKind.SUGGEST_TAGS -> "tags"
    AiKind.SUBSTITUTE -> "substitute"
    AiKind.FILL_WEEK -> "mealplan"
    AiKind.MEAL_TRAIN_IDEAS -> "mealtrain"
    AiKind.ASK -> "ask"
    AiKind.ORGANIZE -> "organize"
    AiKind.TIDY -> "tidy"
}
fun requestData(kind: AiKind, payload: String) = mapOf("kind" to serverKind(kind), "payload" to payload)
fun toQuota(data: Any?): AiQuota? {
    val map = data as? Map<*, *> ?: return null
    val used = (map["used"] as? Number)?.toInt() ?: return null
    val limit = (map["limit"] as? Number)?.toInt() ?: return null
    val plus = map["plus"] == true
    return AiQuota(
        used = used,
        limit = limit,
        resetsOn = (map["resetsOn"] as? String)?.let { runCatching { LocalDate.parse(it) }.getOrNull() },
        plus = plus,
        plusSource = when ((map["source"] as? String)?.lowercase()) {
            "family" -> EntitlementSource.FAMILY
            "play" -> EntitlementSource.PLAY
            else -> if (plus) null else EntitlementSource.NONE
        },
        usedToday = (map["usedToday"] as? Number)?.toInt()?.takeIf { map["dailyLimit"] is Number },
        dailyLimit = (map["dailyLimit"] as? Number)?.toInt()?.takeIf { map["usedToday"] is Number },
    )
}

// ---- recording
fun tag(v: Any?): JsonElement = when (v) {
    null -> JsonObject(mapOf("type" to JsonPrimitive("null")))
    is String -> JsonObject(mapOf("type" to JsonPrimitive("string"), "value" to JsonPrimitive(v)))
    is Boolean -> JsonObject(mapOf("type" to JsonPrimitive("bool"), "value" to JsonPrimitive(v)))
    is Long -> JsonObject(mapOf("type" to JsonPrimitive("int"), "value" to JsonPrimitive(v)))
    is Int -> JsonObject(mapOf("type" to JsonPrimitive("int32"), "value" to JsonPrimitive(v)))
    is Double -> JsonObject(mapOf("type" to JsonPrimitive("double"), "value" to JsonPrimitive(v)))
    is Timestamp -> JsonObject(mapOf("type" to JsonPrimitive("timestamp"), "ms" to JsonPrimitive(v.toDate().time)))
    is FieldValue -> JsonObject(mapOf("type" to JsonPrimitive("fieldvalue"), "op" to JsonPrimitive(v.op), "args" to JsonArray(v.args.map(::tag))))
    is List<*> -> JsonObject(mapOf("type" to JsonPrimitive("list"), "value" to JsonArray(v.map(::tag))))
    is Map<*, *> -> JsonObject(mapOf("type" to JsonPrimitive("map"), "keys" to JsonArray(v.keys.map { JsonPrimitive(it as String) }),
        "value" to JsonObject(v.entries.associate { (k, x) -> k as String to tag(x) })))
    else -> error("untagged ${v.javaClass}")
}

fun recipeJson(r: Recipe): JsonElement = RecipeJson.encodeToJsonElement(Recipe.serializer(), r)
fun groupJson(g: Group): JsonElement = RecipeJson.encodeToJsonElement(Group.serializer(), g)
fun memberJson(m: GroupMember): JsonElement = RecipeJson.encodeToJsonElement(GroupMember.serializer(), m)
fun obj(vararg p: Pair<String, JsonElement>) = JsonObject(mapOf(*p))
fun s(x: String?) = if (x == null) JsonNull else JsonPrimitive(x)

fun main(args: Array<String>) {
    val recipes = listOf(
        Recipe(id = "r1", title = "Pie"),
        Recipe(id = "r2", title = "Tomato soup", favorite = true, rating = 2, notes = "secret", photo = "content://x",
            ingredients = listOf(Ingredient(raw = "2 tomatoes"), Ingredient(raw = "1 cup cream", name = "cream")),
            steps = listOf(Step("Chop."), Step("Simmer 20 minutes.")), servings = 4, tags = listOf("Soup", "Quick"),
            cookedCount = 3, photoRef = "users/ann/recipes/r2/0123456789abcdef0123456789abcdef.jpg"),
        Recipe(id = "r3", title = "Web photo", photo = "https://example.com/p.jpg", prepMinutes = 10, cookMinutes = 5,
            sourceUrl = "https://example.com/r", sourceName = "Example", description = "Ünïcödé \"quoted\" \\ back",
            ingredients = listOf(Ingredient(raw = "  ", name = "salt"))),
        Recipe(id = "r4", title = "Http photo", photo = "http://example.com/p.jpg", boxId = "g9", updatedAt = 99, createdAt = 7),
    )
    val ann = GroupMember("ann", "Ann", photoUrl = "https://x/a.png", role = GroupRole.MEMBER, joinedAt = 1_700_000_000_123L)
    val bob = GroupMember("bob", "Bob")
    val groups = listOf(
        Group("g1", "Family", "ann", listOf(ann), "ABCD2345", 1_702_592_000_123L, 1_700_000_000_000L) to ann,
        Group("g2", "Supper", "bob", listOf(bob), null, null, 0L) to bob,
    )
    val out = LinkedHashMap<String, JsonElement>()
    out["groupData"] = JsonArray(groups.map { (g, m) -> obj("group" to groupJson(g), "creator" to memberJson(m), "data" to tag(groupData(g, m, "SERVER"))) })
    out["memberData"] = JsonArray(listOf(ann, bob).map { obj("member" to memberJson(it), "data" to tag(memberData(it))) })
    out["inviteData"] = JsonArray(listOf(Triple("g1", "ann", 5_000L), Triple("g2", "bob", 1_702_592_000_123L)).map { (g, c, e) ->
        obj("groupId" to JsonPrimitive(g), "createdBy" to JsonPrimitive(c), "expiresAt" to JsonPrimitive(e), "data" to tag(inviteData(g, c, e, "SERVER")))
    })
    val shares = recipes.mapIndexed { i, r -> GroupRecipe("g1", r, "ann", if (i % 2 == 0) "Ann" else null, 1_000L + i, mapOf("ann" to 4)) }
    out["shareFields"] = JsonArray(shares.map { gr ->
        val f = shareFields(gr)
        val back = parseRecipe("g1", gr.recipe.id, f, mapOf("ann" to 5))
        obj("recipe" to recipeJson(gr.recipe), "ownerName" to s(gr.ownerName), "sharedAt" to JsonPrimitive(gr.sharedAt),
            "text" to JsonPrimitive(JsonObject(f).toString()),
            "parsedBack" to (back?.let { obj("recipe" to recipeJson(it.recipe), "ownerName" to s(it.ownerName), "sharedAt" to JsonPrimitive(it.sharedAt)) } ?: JsonNull))
    })
    out["voteFields"] = JsonArray(listOf(1 to 5L, 5 to 1_700_000_000_000L).map { (st, at) -> obj("stars" to JsonPrimitive(st), "at" to JsonPrimitive(at), "text" to JsonPrimitive(JsonObject(voteFields(st, at)).toString())) })
    out["leaveUpdate"] = tag(leaveUpdate("bob"))
    out["removalUpdate"] = tag(removalUpdate("bob", "QRST6789", 5_000L))
    val sessions = listOf(
        SessionRecipe.from(recipes[1]),
        SessionRecipe.from(Recipe(id = "x", title = "  Spaces  ", servings = 5000, steps = List(205) { Step("Step $it") },
            ingredients = List(3) { Ingredient(raw = "x".repeat(1100)) })),
        SessionRecipe("Soup", null, listOf("1 onion"), listOf("Chop")),
    )
    out["sessionData"] = JsonArray(sessions.mapIndexed { i, sr ->
        obj("recipeId" to JsonPrimitive("r$i"), "title" to JsonPrimitive(sr.title), "servings" to (sr.servings?.let { JsonPrimitive(it) } ?: JsonNull),
            "ingredients" to JsonArray(sr.ingredients.map(::JsonPrimitive)), "steps" to JsonArray(sr.steps.map(::JsonPrimitive)),
            "data" to tag(sessionData("r$i", sr, "ann", "Ann", 1_700_021_600_000L, "SERVER")))
    })
    out["sessionFrom"] = JsonArray(listOf(recipes[1], Recipe(id = "x", title = "  Spaces  ", servings = 5000, steps = List(205) { Step("Step $it") },
        ingredients = List(3) { Ingredient(raw = "x".repeat(1100)) })).map { r -> val sr = SessionRecipe.from(r)
        obj("recipe" to recipeJson(r), "title" to JsonPrimitive(sr.title), "servings" to (sr.servings?.let { JsonPrimitive(it) } ?: JsonNull),
            "ingredients" to JsonArray(sr.ingredients.map(::JsonPrimitive)), "steps" to JsonArray(sr.steps.map(::JsonPrimitive))) })
    val progress = listOf(ProgressUpdate("Bob", 9, 3, true), ProgressUpdate("  ", -2, 500, false), ProgressUpdate("N".repeat(80), 2, 3, false))
    out["progressData"] = JsonArray(progress.map { u ->
        obj("name" to JsonPrimitive(u.name), "step" to JsonPrimitive(u.step), "totalSteps" to JsonPrimitive(u.totalSteps), "done" to JsonPrimitive(u.done),
            "data" to tag(progressData(u, "SERVER")))
    })
    val photoInputs = listOf("a", "", "Ünïcödé", "x".repeat(1000))
    out["photoRefs"] = JsonArray(photoInputs.flatMap { content ->
        val h = hashOf(content.toByteArray())
        listOf(Triple("ann", PhotoRefs.Kind.RECIPE, "r1"), Triple("ann", PhotoRefs.Kind.COOK, "c-1_x"), Triple("bad/uid", PhotoRefs.Kind.RECIPE, "r1"),
            Triple("ann", PhotoRefs.Kind.RECIPE, "../r")).map { (u, k, d) ->
            obj("content" to JsonPrimitive(content), "uid" to JsonPrimitive(u), "kind" to JsonPrimitive(k.name), "docId" to JsonPrimitive(d),
                "hash" to JsonPrimitive(h), "ref" to s(PhotoRefs.of(u, k, d, h)))
        }
    })
    out["cookFields"] = JsonArray(listOf(cookFields("r1", 77, 4, "good", "REF"), cookFields("r2", 1_700_000_000_000L, null, null, "REF2"))
        .map { JsonPrimitive(JsonObject(it).toString()) })
    out["simplifyPayload"] = JsonArray(recipes.map { obj("recipe" to recipeJson(it), "payload" to JsonPrimitive(simplifyPayload(it))) })
    val answers = listOf("""{"steps":["Mix the flour and oats.",{"text":"Bake 12 minutes.","detail":"350F"}]}""", """{"stub":true,"steps":["x"]}""",
        "[]", """{"steps":["  ", 3, true, null, {"text":" a ","detail":"  "}, {"detail":"x"}, [1]]}""", "not json", """{"steps":[]}""")
    out["parseSteps"] = JsonArray(answers.map { a -> obj("text" to JsonPrimitive(a), "steps" to (parseSteps(a)?.let { st ->
        JsonArray(st.map { obj("text" to JsonPrimitive(it.text), "detail" to s(it.detail)) }) } ?: JsonNull)) })
    out["requestData"] = JsonArray(AiKind.entries.map { k -> obj("kind" to JsonPrimitive(k.name), "data" to tag(requestData(k, "{\"title\":\"Soup\"}"))) })
    val quotas = listOf<Map<String, Any?>>(
        mapOf("used" to 12, "limit" to 30L, "remaining" to 18.0, "plus" to false, "resetsOn" to "2026-12-01"),
        mapOf("used" to 4, "limit" to 30, "plus" to false, "usedToday" to 4L, "dailyLimit" to 15.0),
        mapOf("used" to 4, "limit" to 30, "plus" to false, "usedToday" to 4),
        mapOf("used" to 1, "limit" to 300, "plus" to true, "source" to "FAMILY"),
        mapOf("used" to 1, "limit" to 300, "plus" to true, "source" to "play"),
        mapOf("used" to 1, "limit" to 300, "plus" to true),
        mapOf("used" to 1.9, "limit" to 30, "resetsOn" to "bad"),
        mapOf("limit" to 30),
    )
    out["toQuota"] = JsonArray(quotas.map { q -> val r = toQuota(q)
        obj("input" to tag(q), "quota" to (r?.let { obj("used" to JsonPrimitive(it.used), "limit" to JsonPrimitive(it.limit), "resetsOn" to s(it.resetsOn?.toString()),
            "plus" to JsonPrimitive(it.plus), "plusSource" to s(it.plusSource?.name), "usedToday" to (it.usedToday?.let(::JsonPrimitive) ?: JsonNull),
            "dailyLimit" to (it.dailyLimit?.let(::JsonPrimitive) ?: JsonNull)) } ?: JsonNull)) })
    File(args[0]).writeText(JsonObject(out).toString())
    println("wrote ${out.size} sections")
}
