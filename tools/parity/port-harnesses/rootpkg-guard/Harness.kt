package harness

import digital.bluegrass.coquina.domain.RecipePhotos
import digital.bluegrass.coquina.domain.tidy.FoodClaims
import digital.bluegrass.coquina.domain.tidy.RecipeNumbers
import java.io.File

/** Reads one escaped line: \\ \n \r \t \uXXXX. */
fun unescape(s: String): String {
    val sb = StringBuilder()
    var i = 0
    while (i < s.length) {
        val c = s[i]
        if (c == '\\' && i + 1 < s.length) {
            when (val n = s[i + 1]) {
                'n' -> { sb.append('\n'); i += 2 }
                'r' -> { sb.append('\r'); i += 2 }
                't' -> { sb.append('\t'); i += 2 }
                '\\' -> { sb.append('\\'); i += 2 }
                'u' -> { sb.append(s.substring(i + 2, i + 6).toInt(16).toChar()); i += 6 }
                else -> { sb.append(c); sb.append(n); i += 2 }
            }
        } else {
            sb.append(c); i++
        }
    }
    return sb.toString()
}

fun js(s: String?): String {
    if (s == null) return "null"
    val sb = StringBuilder("\"")
    for (c in s) {
        when {
            c == '"' -> sb.append("\\\"")
            c == '\\' -> sb.append("\\\\")
            c.code < 0x20 || c.code > 0x7E -> sb.append(String.format("\\u%04x", c.code))
            else -> sb.append(c)
        }
    }
    return sb.append('"').toString()
}

fun lines(path: String): List<String> =
    File(path).readLines(Charsets.UTF_8).filter { it.isNotEmpty() && !it.startsWith("#") }

fun main(args: Array<String>) {
    val out = StringBuilder()
    out.append("{\n\"texts\": [\n")
    out.append(lines(args[0]).map(::unescape).joinToString(",\n") { t ->
        val nums = try {
            "[" + RecipeNumbers.of(t).joinToString(", ") { "[${js(it.value.toString())}, ${js(it.unit)}, ${js(it.word)}]" } + "]"
        } catch (e: Exception) { js(e.javaClass.simpleName) }
        val claims = FoodClaims.of(t).joinToString(", ") { js(it) }
        "{\"text\": ${js(t)}, \"plain\": ${js(RecipeNumbers.plain(t))}, \"numbers\": $nums, \"claims\": [$claims]}"
    })
    out.append("\n],\n\"pairs\": [\n")
    out.append(lines(args[1]).joinToString(",\n") { line ->
        val (a, b) = line.split("|=|").let { listOf(it[0].removeSuffix(" "), it[1].removePrefix(" ")) }.map(::unescape)
        val same = try { RecipeNumbers.same(a, b).toString() } catch (e: Exception) { js(e.javaClass.simpleName) }
        "{\"a\": ${js(a)}, \"b\": ${js(b)}, \"same\": $same,\"claimsSame\": ${FoodClaims.same(a, b)}, \"claimsAdds\": ${FoodClaims.adds(a, b)}}"
    })
    out.append("\n],\n\"misspelled\": [\n")
    val words = listOf("tabelspoons", "tablespons", "teaspons", "farenheight", "fahrenheight", "celcuis", "cupps", "ounses", "grms", "litr", "minuts", "hourz", "in", "tsp")
    out.append(words.flatMap { w -> RecipeNumbers.unitAliases.keys.map { u -> "[${js(w)}, ${js(u)}, ${RecipeNumbers.misspelled(w, u)}, ${RecipeNumbers.editDistance(w, u)}]" } }.joinToString(",\n"))
    out.append("\n],\n\"photos\": [\n")
    out.append(lines(args[2]).map(::unescape).joinToString(",\n") { p ->
        "{\"photo\": ${js(p)}, \"isLocal\": ${RecipePhotos.isLocal(p)}, \"file\": ${js(RecipePhotos.fileOf(p)?.path)}}"
    })
    out.append("\n]\n}\n")
    File(args[3]).writeText(out.toString(), Charsets.UTF_8)
}
