package rsweep

import java.io.File
import kotlin.random.Random

// KotlinRandom sweep: for each seed, 50 draws of every Random call the Kotlin app makes (and the rest of the public
// surface), each from a FRESH Random(seed), plus an interleaved run and repeated shuffles that thread the state.
// Writes JSON: {"intSeeds":[...], "longSeeds":[...], "int":{seed:{...}}, "long":{seed:{...}}}.

val BOUNDS = intArrayOf(1, 2, 3, 5, 7, 10, 16, 31, 32, 37, 64, 100, 255, 256, 1000, 1 shl 20, (1 shl 20) + 1,
    1000000007, 1 shl 30, (1 shl 30) + 1, Int.MAX_VALUE, Int.MAX_VALUE - 1, 1431655766, 123456789)
val RANGES = arrayOf(
    intArrayOf(-3, 17), intArrayOf(Int.MIN_VALUE, Int.MAX_VALUE), intArrayOf(Int.MIN_VALUE, 0), intArrayOf(-1, Int.MAX_VALUE),
    intArrayOf(-2, Int.MAX_VALUE), intArrayOf(0, 1), intArrayOf(5, 6), intArrayOf(-1000, 1000), intArrayOf(Int.MIN_VALUE, Int.MIN_VALUE + 1),
    intArrayOf(Int.MAX_VALUE - 1, Int.MAX_VALUE), intArrayOf(-2000000000, 2000000000), intArrayOf(-1073741824, 1073741824),
    intArrayOf(-1073741825, 1073741824), intArrayOf(100, 164), intArrayOf(Int.MIN_VALUE + 5, 10),
)

fun q(s: Any) = "\"" + s + "\""

fun block(r0: () -> Random): String {
    val sb = StringBuilder("{")
    fun arr(name: String, f: (Random, Int) -> String) {
        val r = r0()
        sb.append(q(name)).append(":[")
        for (i in 0 until 50) { if (i > 0) sb.append(','); sb.append(f(r, i)) }
        sb.append("],")
    }
    arr("nextInt") { r, _ -> r.nextInt().toString() }
    arr("nextIntUntil") { r, i -> r.nextInt(BOUNDS[i % BOUNDS.size]).toString() }
    arr("nextIntRange") { r, i -> val p = RANGES[i % RANGES.size]; r.nextInt(p[0], p[1]).toString() }
    arr("nextLong") { r, _ -> q(r.nextLong()) }
    arr("nextDouble") { r, _ -> q(java.lang.Double.doubleToRawLongBits(r.nextDouble())) }
    arr("nextBoolean") { r, _ -> if (r.nextBoolean()) "1" else "0" }
    arr("nextBits") { r, i -> r.nextBits(i % 33).toString() }
    arr("mix") { r, i ->
        when (i % 7) {
            0 -> r.nextInt().toString()
            1 -> r.nextInt(37).toString()
            2 -> q(r.nextLong())
            3 -> q(java.lang.Double.doubleToRawLongBits(r.nextDouble()))
            4 -> if (r.nextBoolean()) "1" else "0"
            5 -> r.nextInt(-5, 5).toString()
            else -> r.nextInt(1 shl 12).toString()
        }
    }
    // 50 shuffles of growing lists from ONE Random (as WeekFill and pickWelcomeCards do)
    run {
        val r = r0()
        sb.append(q("shuffled")).append(":[")
        for (i in 0 until 50) {
            if (i > 0) sb.append(',')
            val xs = (0 until (i % 25)).toList()
            sb.append(xs.shuffled(r).joinToString(",", "[", "]"))
        }
        sb.append("],")
    }
    // InviteCodes.generate-style: 50 x 8 nextInt(31)
    run {
        val r = r0()
        sb.append(q("invite")).append(":[")
        for (i in 0 until 400) { if (i > 0) sb.append(','); sb.append(r.nextInt(31)) }
        sb.append("]")
    }
    sb.append("}")
    return sb.toString()
}

fun main(args: Array<String>) {
    val intSeeds = LinkedHashSet<Int>(listOf(0, 1, -1, 42, Int.MIN_VALUE, Int.MAX_VALUE, 2, 3, 7, 11, 123456789, -123456789,
        1 shl 30, -(1 shl 30), 0x55555555, -0x55555556, 65535, 65536, -65536, 1000, 2026, 20261124))
    var x = 0x9E3779B97F4A7C15uL.toLong()
    while (intSeeds.size < 320) { x = x * 6364136223846793005L + 1442695040888963407L; intSeeds += (x ushr 32).toInt() }
    val longSeeds = LinkedHashSet<Long>(listOf(0L, 1L, -1L, 42L, Long.MIN_VALUE, Long.MAX_VALUE, 1L shl 32, -(1L shl 32),
        (1L shl 32) + 1, 0xFFFFFFFFL, Int.MIN_VALUE.toLong(), Int.MAX_VALUE.toLong(), Int.MAX_VALUE.toLong() + 1, 1732400000000L))
    while (longSeeds.size < 80) { x = x * 6364136223846793005L + 1442695040888963407L; longSeeds += x }

    val out = StringBuilder("{")
    out.append(q("intSeeds")).append(':').append(intSeeds.joinToString(",", "[", "]")).append(',')
    out.append(q("longSeeds")).append(':').append(longSeeds.joinToString(",", "[", "]") { q(it) }).append(',')
    out.append(q("int")).append(":{")
    intSeeds.forEachIndexed { k, s -> if (k > 0) out.append(','); out.append(q(s)).append(':').append(block { Random(s) }) }
    out.append("},")
    out.append(q("long")).append(":{")
    longSeeds.forEachIndexed { k, s -> if (k > 0) out.append(','); out.append(q(s)).append(':').append(block { Random(s) }) }
    out.append("}}")
    File(args[0]).writeText(out.toString())
    println("wrote ${args[0]} intSeeds=${intSeeds.size} longSeeds=${longSeeds.size} bytes=${out.length}")
}
