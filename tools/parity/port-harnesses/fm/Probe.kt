package fmprobe

import digital.bluegrass.coquina.domain.sync.FieldMerge
import digital.bluegrass.coquina.domain.sync.StampedDoc
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull

// Prints code-unit escapes so the reference file is pure ASCII.
fun esc(s: String): String = buildString {
    for (c in s) if (c.code in 0x20..0x7e) append(c) else append("{U+%04X}".format(c.code))
}

fun p(label: String, v: Any?) = println("$label\t${esc(v.toString())}")

fun s(v: String) = JsonPrimitive(v)

fun one(v: JsonElement, at: Long = 7) = StampedDoc(mapOf("f" to v), mapOf("f" to at))

fun main() {
    // ---- toString
    val els = linkedMapOf<String, JsonElement>(
        "str" to s("Apple"),
        "empty" to s(""),
        "quote" to s("a\"b"),
        "backslash" to s("back\\slash"),
        "controls" to s("line\nbreak\ttab\r\b\u000c"),
        "lowctl" to s("\u0001\u001f\u0000"),
        "raw" to s("/ \u007f   é 😀"),
        "lone" to s("\uD800x"),
        "int4" to JsonPrimitive(4),
        "long4" to JsonPrimitive(4L),
        "longneg" to JsonPrimitive(-7L),
        "longmax" to JsonPrimitive(Long.MAX_VALUE),
        "d1" to JsonPrimitive(1.0),
        "d1em4" to JsonPrimitive(0.0001),
        "d0001" to JsonPrimitive(0.001),
        "d1e7" to JsonPrimitive(1.0E7),
        "d9999999" to JsonPrimitive(9999999.0),
        "d100" to JsonPrimitive(100.0),
        "dneg0" to JsonPrimitive(-0.0),
        "d0" to JsonPrimitive(0.0),
        "d15" to JsonPrimitive(1.5),
        "d03" to JsonPrimitive(0.1 + 0.2),
        "dmin" to JsonPrimitive(4.9E-324),
        "dmax" to JsonPrimitive(Double.MAX_VALUE),
        "d1e21" to JsonPrimitive(1.0E21),
        "dmixed" to JsonPrimitive(123456.789),
        "dnan" to JsonPrimitive(Double.NaN),
        "dinf" to JsonPrimitive(Double.NEGATIVE_INFINITY),
        "true" to JsonPrimitive(true),
        "false" to JsonPrimitive(false),
        "null" to JsonNull,
        "nullStr" to JsonPrimitive(null as String?),
        "arr" to JsonArray(listOf(s("a"), JsonPrimitive(1), JsonPrimitive(2.5), JsonNull, JsonPrimitive(true))),
        "obj" to JsonObject(linkedMapOf("min" to JsonPrimitive(1.0), "max" to JsonNull)),
        "nested" to JsonObject(linkedMapOf("k\"ey" to JsonArray(listOf(JsonObject(emptyMap()), JsonArray(emptyList()))), "n" to JsonPrimitive(1.0E-4))),
        "emptyArr" to JsonArray(emptyList()),
        "emptyObj" to JsonObject(emptyMap()),
    )
    for ((k, v) in els) p("TOSTRING $k", v)

    // ---- equality
    p("EQ int-long", JsonPrimitive(1) == JsonPrimitive(1L))
    p("EQ int-double", JsonPrimitive(1) == JsonPrimitive(1.0))
    p("EQ str-int", JsonPrimitive("1") == JsonPrimitive(1))
    p("EQ zero-negzero", JsonPrimitive(0.0) == JsonPrimitive(-0.0))
    p("EQ nan-nan", JsonPrimitive(Double.NaN) == JsonPrimitive(Double.NaN))
    p("EQ null-nullStr", JsonNull == JsonPrimitive(null as String?))
    p("EQ strNull-null", JsonPrimitive("null") == JsonNull)
    p("EQ obj-order", JsonObject(linkedMapOf("a" to JsonPrimitive(1), "b" to JsonPrimitive(2))) == JsonObject(linkedMapOf("b" to JsonPrimitive(2), "a" to JsonPrimitive(1))))
    p("EQ arr-order", JsonArray(listOf(JsonPrimitive(1), JsonPrimitive(2))) == JsonArray(listOf(JsonPrimitive(2), JsonPrimitive(1))))
    p("EQ true-parsed", JsonPrimitive(true) == Json.parseToJsonElement("true"))
    p("EQ double-parsed", JsonPrimitive(1.0E7) == Json.parseToJsonElement("1.0E7"))
    p("EQ str-true-bool", JsonPrimitive("true") == JsonPrimitive(true))

    // ---- isDeleted / booleanOrNull
    val delVals = linkedMapOf<String, JsonElement>(
        "bool-true" to JsonPrimitive(true),
        "bool-false" to JsonPrimitive(false),
        "str-true" to s("true"),
        "str-TRUE" to s("TRUE"),
        "str-True" to s("True"),
        "str-false-longs" to s("falſe"),
        "str-space-true" to s(" true"),
        "str-true-space" to s("true "),
        "str-fullwidth" to s("ｔrue"),
        "str-FALSE" to s("FALSE"),
        "str-empty" to s(""),
        "str-false-longs" to s("falſe"),
        "str-space-true" to s(" true"),
        "str-true-space" to s("true "),
        "str-fullwidth" to s("ｔrue"),
        "str-FALSE" to s("FALSE"),
        "str-empty" to s(""),
        "int-1" to JsonPrimitive(1),
        "null" to JsonNull,
        "obj" to JsonObject(mapOf("x" to JsonPrimitive(true))),
        "arr" to JsonArray(listOf(JsonPrimitive(true))),
    )
    for ((k, v) in delVals) p("ISDELETED $k", StampedDoc(mapOf(FieldMerge.DELETED to v), emptyMap()).isDeleted)
    for ((k, v) in delVals) p("BOOLEANORNULL $k", (v as? JsonPrimitive)?.booleanOrNull)

    // ---- tie-breaks: both orders, value printed
    val pairs = listOf<Triple<String, JsonElement, JsonElement>>(
        Triple("quote-vs-bang", s("Soup"), s("Soup!")),
        Triple("quote-vs-space", s("Soup"), s("Soup ")),
        Triple("plain-prefix", s("Soup"), s("Soupy")),
        Triple("escquote-vs-hash", s("a\""), s("a#")),
        Triple("ctl-vs-A", s("\u0001"), s("A")),
        Triple("newline-vs-bang", s("line\nx"), s("line!x")),
        Triple("tab-vs-hash", s("a\tb"), s("a#b")),
        Triple("long10-vs-9.5", JsonPrimitive(10L), JsonPrimitive(9.5)),
        Triple("long1-vs-1.0", JsonPrimitive(1L), JsonPrimitive(1.0)),
        Triple("1em4-vs-0.001", JsonPrimitive(0.0001), JsonPrimitive(0.001)),
        Triple("1e7-vs-1.5", JsonPrimitive(1.0E7), JsonPrimitive(1.5)),
        Triple("1e7-vs-9999999", JsonPrimitive(1.0E7), JsonPrimitive(9999999.0)),
        Triple("negzero-vs-zero", JsonPrimitive(-0.0), JsonPrimitive(0.0)),
        Triple("0.3-vs-0.1+0.2", JsonPrimitive(0.3), JsonPrimitive(0.1 + 0.2)),
        Triple("null-vs-str", JsonNull, s("x")),
        Triple("null-vs-emptystr", JsonNull, s("")),
        Triple("null-vs-long", JsonNull, JsonPrimitive(5L)),
        Triple("null-vs-true", JsonNull, JsonPrimitive(true)),
        Triple("null-vs-false", JsonNull, JsonPrimitive(false)),
        Triple("null-vs-obj", JsonNull, JsonObject(mapOf("a" to JsonPrimitive(1)))),
        Triple("null-vs-arr", JsonNull, JsonArray(listOf(JsonPrimitive(1)))),
        Triple("true-vs-strtrue", JsonPrimitive(true), s("true")),
        Triple("true-vs-false", JsonPrimitive(true), JsonPrimitive(false)),
        Triple("str4-vs-long4", s("4"), JsonPrimitive(4L)),
        Triple("ff61-vs-emoji", s("｡"), s("😀")),
        Triple("eacute-vs-z", s("é"), s("z")),
        Triple("obj-max-null-vs-2", JsonObject(linkedMapOf("min" to JsonPrimitive(1.0), "max" to JsonNull)), JsonObject(linkedMapOf("min" to JsonPrimitive(1.0), "max" to JsonPrimitive(2.0)))),
        Triple("obj-keyorder", JsonObject(linkedMapOf("a" to JsonPrimitive(1), "b" to JsonPrimitive(2))), JsonObject(linkedMapOf("b" to JsonPrimitive(2), "a" to JsonPrimitive(1)))),
        Triple("arr-longer", JsonArray(listOf(s("a"), s("b"))), JsonArray(listOf(s("a")))),
        Triple("arr-vs-str", JsonArray(listOf(s("a"))), s("a")),
    )
    for ((name, x, y) in pairs) {
        val xy = FieldMerge.merge(one(x), one(y)).fields.getValue("f")
        val yx = FieldMerge.merge(one(y), one(x)).fields.getValue("f")
        p("TIE $name xy", xy)
        p("TIE $name yx", yx)
        p("TIE $name commutes", FieldMerge.merge(one(x), one(y)) == FieldMerge.merge(one(y), one(x)))
    }

    p("TIE deleted-vs-undeleted", FieldMerge.merge(StampedDoc.deleted(5), StampedDoc.stamped(mapOf(FieldMerge.DELETED to JsonPrimitive(false)), 5)))
    p("TIE undeleted-vs-deleted", FieldMerge.merge(StampedDoc.stamped(mapOf(FieldMerge.DELETED to JsonPrimitive(false)), 5), StampedDoc.deleted(5)))

    // ---- whole docs
    val a = StampedDoc(linkedMapOf("title" to s("A"), "notes" to s("x")), linkedMapOf("title" to 1L, "notes" to 2L))
    val b = StampedDoc(linkedMapOf("rating" to JsonPrimitive(4), "title" to s("B")), linkedMapOf("rating" to 3L, "title" to 1L))
    p("DOC merge-ab", FieldMerge.merge(a, b))
    p("DOC merge-ba", FieldMerge.merge(b, a))
    p("DOC stamped", StampedDoc.stamped(linkedMapOf("title" to s("x"), FieldMerge.DELETED to JsonPrimitive(true)), 5))
    p("DOC deleted", StampedDoc.deleted(9))
    p("DOC empty", StampedDoc.EMPTY)
    val legacy = StampedDoc(linkedMapOf("title" to s("Legacy"), "n" to JsonPrimitive(2.0)), emptyMap())
    p("DOC legacy-self", FieldMerge.merge(legacy, legacy))
    p("DOC legacy-self-equal", FieldMerge.merge(legacy, legacy) == legacy)
    val extraTs = StampedDoc(linkedMapOf("title" to s("T")), linkedMapOf("title" to 4L, "ghost" to 99L))
    p("DOC extraTs-lastChange", extraTs.lastChange)
    p("DOC extraTs-self", FieldMerge.merge(extraTs, extraTs))
    p("DOC empty-lastChange", StampedDoc.EMPTY.lastChange)
    p("DOC neg-lastChange", StampedDoc(mapOf("a" to s("x")), mapOf("a" to -5L)).lastChange)

    // revive: newest of several, string "true" tombstone, zero stamps
    val del = StampedDoc(
        linkedMapOf("title" to s("Soup"), FieldMerge.DELETED to s("true"), "notes" to s("n")),
        linkedMapOf("title" to 1L, FieldMerge.DELETED to 20L, "notes" to 25L),
    )
    val edit = StampedDoc(linkedMapOf("rating" to JsonPrimitive(3), "title" to s("New")), linkedMapOf("rating" to 40L, "title" to 30L))
    p("REVIVE del-edit", FieldMerge.merge(del, edit))
    p("REVIVE edit-del", FieldMerge.merge(edit, del))
    p("REVIVE del-alone", FieldMerge.merge(del, StampedDoc.EMPTY))
    val zero = StampedDoc(linkedMapOf("title" to s("x"), FieldMerge.DELETED to JsonPrimitive(true)), emptyMap())
    p("REVIVE zero", FieldMerge.merge(zero, StampedDoc.EMPTY))
    p("REVIVE onlyDeleted", FieldMerge.merge(StampedDoc.deleted(3), StampedDoc.EMPTY))
    val undelete = StampedDoc(linkedMapOf(FieldMerge.DELETED to JsonPrimitive(false)), linkedMapOf(FieldMerge.DELETED to 50L))
    p("REVIVE undelete", FieldMerge.merge(del, undelete))

    // changes: value typing counts, stamps count
    val base = StampedDoc(linkedMapOf("amount" to JsonPrimitive(1L), "n" to JsonPrimitive(4), "s" to s("1")), linkedMapOf("amount" to 5L, "n" to 5L, "s" to 5L))
    val merged = StampedDoc(linkedMapOf("amount" to JsonPrimitive(1.0), "n" to JsonPrimitive(4L), "s" to JsonPrimitive(1)), linkedMapOf("amount" to 5L, "n" to 5L, "s" to 5L))
    p("CHANGES typing", FieldMerge.changes(base, merged))
    val stampOnly = StampedDoc(linkedMapOf("amount" to JsonPrimitive(1L), "n" to JsonPrimitive(4), "s" to s("1"), "new" to JsonNull), linkedMapOf("amount" to 6L, "n" to 5L, "s" to 5L))
    p("CHANGES stamps", FieldMerge.changes(base, stampOnly))

    // diff
    val before = linkedMapOf("a" to JsonPrimitive(1L), "b" to JsonNull, "c" to s("x"), "e" to JsonPrimitive(0.0))
    val after = linkedMapOf("a" to JsonPrimitive(1.0), "d" to JsonNull, "e" to JsonPrimitive(-0.0))
    p("DIFF typed", FieldMerge.diff(before, after))
    p("DIFF null-to-null", FieldMerge.diff(linkedMapOf("x" to JsonNull), linkedMapOf("x" to JsonNull)))

    // applyTo keeps local order, appends new keys, removes nulls
    val local = linkedMapOf("a" to s("1"), "b" to s("2"), "c" to s("3"))
    val m2 = StampedDoc(linkedMapOf("b" to JsonNull, "d" to JsonPrimitive(1), "a" to s("z"), "zz" to JsonNull), emptyMap())
    p("APPLY order", FieldMerge.applyTo(local, m2))

    // coalesce with equal stamps: value decides, not order
    p("COALESCE B-then-A", FieldMerge.coalesce(listOf(mapOf("t" to s("B")) to 1L, mapOf("t" to s("A")) to 1L)))
    p("COALESCE A-then-B", FieldMerge.coalesce(listOf(mapOf("t" to s("A")) to 1L, mapOf("t" to s("B")) to 1L)))
    p("COALESCE older-later", FieldMerge.coalesce(listOf(mapOf("t" to s("new"), "u" to s("1")) to 9L, mapOf("t" to s("old")) to 3L)))
    p("COALESCE empty", FieldMerge.coalesce(emptyList()))
}
