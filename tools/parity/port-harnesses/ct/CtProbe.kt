@file:OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)

package ctprobe

import digital.bluegrass.coquina.domain.cooktogether.*
import digital.bluegrass.coquina.domain.model.Ingredient
import digital.bluegrass.coquina.domain.model.Recipe
import digital.bluegrass.coquina.domain.model.Step
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import java.io.File
import kotlin.random.Random

fun q(s: String?): String = if (s == null) "null" else buildString {
    append('"')
    for (c in s) {
        when {
            c == '"' -> append("\\\"")
            c == '\\' -> append("\\\\")
            c.code < 0x20 || c.code > 0x7E -> append("\\u%04x".format(c.code))
            else -> append(c)
        }
    }
    append('"')
}

fun arr(items: List<String>): String = items.joinToString(",", "[", "]")
fun sarr(items: List<String?>): String = arr(items.map { q(it) })

const val T0 = 1_700_000_000_000L
val H6 = CookTogetherLimits.SESSION_MILLIS

val ws = listOf(" ", "\t", "\n", "\u000B", "\u000C", "\r", "\u001C", "\u001F", "\u0085", " ", " ", " ",
    " ", " ", " ", "　", "﻿", "​", "\u0000", "⁠")
val words = listOf("Soup", "1 cup flour", "2 eggs", "½ tsp salt", "Crème", "😀", "x", "Ω",
    "1 (14 oz) can tomatoes", "salt to taste", "Juice of 1 lemon", "3-4 cloves garlic")

fun text(r: Random, maxPieces: Int): String =
    (0 until r.nextInt(0, maxPieces + 1)).joinToString("") { if (r.nextInt(3) == 0) ws.random(r) else words.random(r) }

fun main(args: Array<String>) {
    val out = StringBuilder("{\n")
    val r = Random(20261124)

    // ---- CookProgress label / fraction / toString
    val steps = listOf(-3, -1, 0, 1, 2, 3, 4, 5, 6, 7, 199, 200, 201, Int.MAX_VALUE, Int.MIN_VALUE, Int.MAX_VALUE - 1)
    val totals = listOf(-1, 0, 1, 3, 5, 7, 200, Int.MAX_VALUE, 16_777_217, 3)
    val prog = mutableListOf<String>()
    for (s in steps) for (t in totals) for (d in listOf(false, true)) {
        val p = CookProgress("u", "Bob", s, t, d, T0)
        prog += arr(listOf(s.toString(), t.toString(), d.toString(), q(p.label), q(p.fraction.toDouble().toString()), q(p.toString())))
    }
    out.append("\"progress\": ").append(arr(prog)).append(",\n")

    // ---- ProgressUpdate.bounded
    val names = listOf("", " ", "  ", "\t", " ", " Bob", "Bob\u0085", "\u001F x \u001C", "﻿Bob", "​Bob",
        "a".repeat(59), "a".repeat(60), "a".repeat(61), "a".repeat(59) + "😀", "  " + "n".repeat(100),
        "　　Ann　", "Bob", "Böb", "\u0000")
    val pairs = listOf(-3 to 4, 300 to 250, 5 to -1, 0 to 0, Int.MAX_VALUE to Int.MAX_VALUE, Int.MIN_VALUE to 200,
        2 to 5, 200 to 200, 201 to 201, -1 to -1)
    val bounded = mutableListOf<String>()
    for (n in names) for ((s, t) in pairs) for (d in listOf(false, true)) {
        if (d && r.nextInt(3) != 0) continue
        val b = ProgressUpdate(n, s, t, d).bounded()
        bounded += arr(listOf(q(n), s.toString(), t.toString(), d.toString(), q(b.toString()), q(b.name)))
    }
    out.append("\"bounded\": ").append(arr(bounded)).append(",\n")

    // ---- SessionRecipe.from / toRecipe
    val snaps = mutableListOf<String>()
    val fixedTitles = listOf("", "   ", " ", " Soup ", " Soup ", "\u0085x", "​", "﻿",
        "T".repeat(199), "T".repeat(200), "T".repeat(201), "T".repeat(300), "a".repeat(199) + "😀" + "b",
        " ".repeat(5) + "a".repeat(205), " " + "a".repeat(205), "\u001C\u001D\u001E\u001FSoup")
    val servingsPool = listOf(null, 0, 1, 2, 4, 1000, 1001, -1, Int.MAX_VALUE, Int.MIN_VALUE)
    fun addSnap(title: String, servings: Int?, ings: List<String>, stps: List<String>, back: Boolean) {
        val recipe = Recipe(id = "r1", title = title, servings = servings,
            ingredients = ings.map { Ingredient(raw = it) }, steps = stps.map { Step(text = it) })
        val s = SessionRecipe.from(recipe)
        snaps += "{\"title\":${q(title)},\"servings\":${servings ?: "null"},\"ingredients\":${sarr(ings)},\"steps\":${sarr(stps)}," +
            "\"from\":${q(s.toString())},\"back\":${if (back) q(s.toRecipe("ct_g_s").toString()) else "null"}}"
    }
    for (t in fixedTitles) addSnap(t, servingsPool.random(r), listOf(text(r, 3)), listOf(text(r, 3)), true)
    for (sv in servingsPool) addSnap("Soup", sv, emptyList(), listOf("Boil"), true)
    for (i in 0 until 120) {
        val ings = (0 until r.nextInt(0, 6)).map { text(r, 4) }
        val stps = (0 until r.nextInt(0, 5)).map { text(r, 4) }
        addSnap(text(r, 5), servingsPool.random(r), ings, stps, true)
    }
    val longLines = listOf("x".repeat(999), "x".repeat(1000), "x".repeat(1001), "x".repeat(999) + "😀",
        "  " + "y".repeat(1000) + "  ", " " + "z".repeat(1000))
    addSnap("Long", 4, longLines, longLines, false)
    for (k in listOf(149, 150, 151, 160)) {
        val ings = (0 until k).map { if (it % 7 == 3) ws.random(r) else "$it x" }
        val stps = (0 until k + 50).map { if (it % 9 == 4) " " else "Step $it" }
        addSnap("Many $k", 2, ings, stps, false)
    }
    out.append("\"snapshot\": ").append(arr(snaps)).append(",\n")

    // ---- CookSession closesAt / isOpen / isHost
    val recipe = SessionRecipe("Soup", 4, listOf("1 onion"), listOf("Chop", "Simmer", "Blend"))
    val sess = mutableListOf<String>()
    val starts = listOf(0L, T0, Long.MAX_VALUE - 1000, Long.MIN_VALUE, -5L)
    val nows = listOf(T0 - 1, T0, T0 + H6 - 1, T0 + H6, Long.MAX_VALUE, Long.MIN_VALUE, 0L)
    for (st in starts) for (e in listOf(T0, T0 + H6, T0 + H6 + 1, Long.MAX_VALUE, Long.MIN_VALUE, st + 10))
        for (status in CookSessionStatus.entries) for (n in nows) {
            if (r.nextInt(4) != 0) continue
            val c = CookSession("s1", "g1", "r1", recipe, "ann", "Ann", st, e, status)
            sess += arr(listOf(st.toString(), e.toString(), q(status.name), n.toString(), c.closesAt.toString(), c.isOpen(n).toString()))
        }
    out.append("\"sessions\": ").append(arr(sess)).append(",\n")

    // ---- CookTogetherCard.of
    val cards = mutableListOf<String>()
    val variants = listOf(
        null,
        CookSession("s1", "g1", "r1", recipe, "ann", "Ann", T0, T0 + H6, CookSessionStatus.OPEN),
        CookSession("s2", "g1", "r1", recipe, "ann", "Ann", T0, T0 + H6, CookSessionStatus.ENDED),
        CookSession("s3", "g1", "r1", recipe, "ann", "Ann", T0, T0 + 48 * 3_600_000L, CookSessionStatus.OPEN),
        CookSession("s4", "g1", "r1", recipe, "ann", "Ann", T0, T0 + 1000, CookSessionStatus.OPEN),
    )
    for ((vi, v) in variants.withIndex()) for (host in listOf(false, true)) for (n in listOf(T0 - 1, T0, T0 + 999, T0 + 1000, T0 + H6)) {
        cards += arr(listOf(vi.toString(), host.toString(), n.toString(), q(CookTogetherCard.of(host, v, n).toString())))
    }
    out.append("\"cardVariants\": ").append(sarr(variants.map { it?.toString() })).append(",\n")
    out.append("\"cards\": ").append(arr(cards)).append(",\n")

    // ---- listedSessions / newestOpen
    val lists = mutableListOf<String>()
    for (i in 0 until 250) {
        val n = r.nextInt(0, 7)
        val list = (0 until n).map { k ->
            CookSession("id$k", "g1", "r1", recipe, "ann", "Ann",
                listOf(T0 - H6, T0 - 10, T0, T0, T0 + 5, T0 + 10).random(r),
                listOf(T0 - 1, T0, T0 + 1, T0 + 100, T0 + H6, T0 + 2 * H6).random(r),
                CookSessionStatus.entries.random(r))
        }
        val now = listOf(T0 - 20, T0, T0 + 1, T0 + 99, T0 + 100, T0 + H6 - 11).random(r)
        val rows = list.map { arr(listOf(q(it.id), it.startedAt.toString(), it.endsAt.toString(), q(it.status.name))) }
        lists += "{\"sessions\":${arr(rows)},\"now\":$now,\"listed\":${sarr(listedSessions(list, now).map { it.id })},\"newest\":${q(newestOpen(list, now)?.id)}}"
    }
    out.append("\"lists\": ").append(arr(lists)).append(",\n")

    // ---- Stuck.isStuck
    val stuck = mutableListOf<String>()
    for (d in listOf(false, true)) for (u in listOf(0L, -1L, 1L, T0, Long.MIN_VALUE, Long.MAX_VALUE))
        for (n in listOf(T0, T0 + 299_999, T0 + 300_000, Long.MAX_VALUE, Long.MIN_VALUE))
            for (a in listOf<Long?>(null, 0L, -1L, 1000L, Long.MAX_VALUE)) {
                val p = CookProgress("u", "Bob", 1, 5, d, u)
                val res = if (a == null) Stuck.isStuck(p, n) else Stuck.isStuck(p, n, a)
                stuck += arr(listOf(d.toString(), u.toString(), n.toString(), a?.toString() ?: "null", res.toString()))
            }
    out.append("\"stuck\": ").append(arr(stuck)).append(",\n")

    // ---- ProgressWriter traces under virtual time
    val writer = mutableListOf<String>()
    val wNames = listOf("Bob", "  Ann  ", "", " ", "n".repeat(70))
    val totalsPool = listOf(0, 3, 5, 5, 5, 8, 250, -1)
    val advPool = listOf(0, 1, 100, 299, 300, 500, 999, 1000, 1001, 1100, 1500, 2000, 5000)
    for (i in 0 until 300) {
        val name = wNames.random(r)
        val debounce = listOf(0L, 1L, 250L, 1000L, 1000L, 1000L).random(r)
        val latency = listOf(0L, 0L, 0L, 1L, 100L, 700L, 1000L, 1500L).random(r)
        val ops = mutableListOf<List<Any>>()
        repeat(r.nextInt(4, 26)) {
            when (r.nextInt(100)) {
                in 0..29 -> ops += listOf("step", r.nextInt(-2, 9), totalsPool.random(r))
                in 30..39 -> ops += listOf("start", r.nextInt(-2, 9), totalsPool.random(r))
                in 40..46 -> ops += listOf("done", totalsPool.random(r))
                in 47..54 -> ops += listOf("flush")
                in 55..79 -> ops += listOf("adv", if (r.nextBoolean()) advPool.random(r) else r.nextInt(0, 3000))
                in 80..91 -> ops += listOf("cur")
                else -> ops += listOf("fail", r.nextInt(2))
            }
        }
        val log = mutableListOf<String>()
        runTest {
            var fail = false
            val w = ProgressWriter(backgroundScope, name, debounce) { u ->
                val f = fail
                log += "${testScheduler.currentTime}:try:$u"
                if (latency > 0) delay(latency)
                if (f) error("offline")
                log += "${testScheduler.currentTime}:ok:$u"
            }
            for (op in ops) when (op[0]) {
                "step" -> w.step(op[1] as Int, op[2] as Int)
                "start" -> w.start(op[1] as Int, op[2] as Int)
                "done" -> w.done(op[1] as Int)
                "flush" -> w.flush()
                "adv" -> advanceTimeBy((op[1] as Int).toLong())
                "cur" -> runCurrent()
                "fail" -> fail = op[1] == 1
            }
            advanceTimeBy(60_000)
            runCurrent()
        }
        val opsJson = arr(ops.map { op -> arr(op.map { if (it is String) q(it) else it.toString() }) })
        writer += "{\"name\":${q(name)},\"debounce\":$debounce,\"latency\":$latency,\"ops\":$opsJson,\"log\":${sarr(log)}}"
    }
    out.append("\"writer\": ").append(arr(writer)).append(",\n")

    // ---- FakeCookTogetherRemote traces
    val fakes = mutableListOf<String>()
    val uids = listOf("ann", "ann", "bob", "bob", "cat", "dan", null)
    val groups = listOf("g1", "g2")
    val sids = listOf("s1", "s1", "s2", "s2", "s3", "x")
    for (i in 0 until 150) {
        var me: String? = "ann"
        var now = T0
        val remote = FakeCookTogetherRemote(
            now = { now },
            currentUid = { me },
            isGroupOwner = { g, uid -> (g == "g1" && uid == "ann") || (g == "g2" && uid == "bob") },
            isGroupMember = { _, uid -> uid != "dan" },
        )
        val log = mutableListOf<String>()
        val handles = mutableListOf<AutoCloseable>()
        val ops = mutableListOf<List<Any?>>()
        var genMe: String? = "ann"
        repeat(r.nextInt(5, 30)) {
            when (r.nextInt(100)) {
                in 0..11 -> { genMe = uids.random(r); ops += listOf("me", genMe) }
                in 12..19 -> ops += listOf("now", listOf(1L, 1000L, H6 / 2, H6, 3_600_000L).random(r))
                in 20..34 -> ops += listOf("start", groups.random(r), "r1", (if (r.nextInt(10) < 7) genMe else uids.random(r)) ?: "ann", "Host", listOf(H6, H6 - 1, 1000L, 48 * 3_600_000L, -5L).random(r))
                in 35..41 -> ops += listOf("end", groups.random(r), sids.random(r))
                in 42..64 -> ops += listOf("write", groups.random(r), sids.random(r), (if (r.nextInt(10) < 7) genMe else uids.random(r)) ?: "bob", names.random(r), r.nextInt(-2, 5), listOf(0, 2, 3, 250).random(r), r.nextBoolean())
                in 65..71 -> ops += listOf("listenOpen", groups.random(r))
                in 72..78 -> ops += listOf("listenOne", groups.random(r), sids.random(r))
                in 79..86 -> ops += listOf("listenProgress", groups.random(r), sids.random(r))
                in 87..92 -> ops += listOf("close", r.nextInt(0, 6))
                else -> ops += listOf("seedProgress", groups.random(r), sids.random(r), uids.random(r) ?: "cat", "Seed", r.nextInt(0, 4), 3, r.nextBoolean(), listOf(0L, T0, T0 - 1).random(r))
            }
        }
        runBlocking {
            for (op in ops) {
                val tag = op[0] as String
                fun res(block: suspend () -> String) {
                    val result = runCatching { runBlocking { block() } }
                    log += result.fold({ "ok:$it" }, { e -> if (e is CookTogetherException) "err:${e.message}" else "THROW:${e::class.simpleName}" })
                }
                when (tag) {
                    "me" -> me = op[1] as String?
                    "now" -> now += op[1] as Long
                    "start" -> res { remote.startSession(op[1] as String, op[2] as String, recipe, op[3] as String, op[4] as String, now + (op[5] as Long)) }
                    "end" -> res { remote.endSession(op[1] as String, op[2] as String); "ended" }
                    "write" -> res { remote.writeProgress(op[1] as String, op[2] as String, op[3] as String, ProgressUpdate(op[4] as String, op[5] as Int, op[6] as Int, op[7] as Boolean)); "written" }
                    "listenOpen" -> { val k = handles.size; handles += remote.listenOpenSessions(op[1] as String, { log += "L$k:open:" + it.map { s -> "${s.id}/${s.status}/${s.endsAt - T0}" } }, { log += "L$k:err:${it.message}" }) }
                    "listenOne" -> { val k = handles.size; handles += remote.listenSession(op[1] as String, op[2] as String, { log += "L$k:one:" + it?.let { s -> "${s.id}/${s.status}" } }, { log += "L$k:err:${it.message}" }) }
                    "listenProgress" -> { val k = handles.size; handles += remote.listenProgress(op[1] as String, op[2] as String, { log += "L$k:prog:$it" }, { log += "L$k:err:${it.message}" }) }
                    "close" -> { val k = op[1] as Int; if (k < handles.size) { handles[k].close(); log += "closed L$k" } }
                    "seedProgress" -> remote.seedProgress(op[1] as String, op[2] as String, CookProgress(op[3] as String, op[4] as String, op[5] as Int, op[6] as Int, op[7] as Boolean, op[8] as Long))
                }
            }
        }
        log += "sessions:" + remote.allSessions().map { "${it.groupId}/${it.id}/${it.status}/${it.startedAt - T0}/${it.endsAt - T0}" }
        log += "writes:" + remote.progressWrites.map { "${it.first}=${it.second}" }
        val opsJson = arr(ops.map { op -> arr(op.map { when (it) { null -> "null"; is String -> q(it); else -> it.toString() } }) })
        fakes += "{\"ops\":$opsJson,\"log\":${sarr(log)}}"
    }
    out.append("\"fake\": ").append(arr(fakes)).append("\n}\n")
    File(args[0]).writeText(out.toString())
    println("wrote ${args[0]}: ${out.length} chars")
}
