package mtprobe

import digital.bluegrass.coquina.domain.mealtrain.*
import kotlinx.serialization.json.*
import java.io.File
import java.time.*

// Reference values for the Dart port of MealTrain.kt. Runs the REAL compiled MealTrainLogic (harness/out) on JDK 21.

fun d(s: String): LocalDate = LocalDate.parse(s)

fun claimJson(c: Claim?): JsonElement = if (c == null) JsonNull else buildJsonObject {
    put("uid", c.volunteerUid); put("name", c.volunteerName); put("dish", c.dishTitle); put("kind", c.kind.name)
    put("recipeId", c.recipeId); put("note", c.note)
}

fun slotJson(s: MealSlot): JsonElement = buildJsonObject {
    put("id", s.id); put("trainId", s.trainId); put("day", s.day.toString()); put("claim", claimJson(s.claim)); put("updatedAt", s.updatedAt)
}

fun trainJson(t: MealTrain): JsonElement = buildJsonObject {
    put("id", t.id); put("groupId", t.groupId); put("organizerUid", t.organizerUid); put("recipientName", t.recipientName)
    put("start", t.start.toString()); put("end", t.end.toString()); put("daysNeededMask", t.daysNeededMask)
    put("takeoutOk", t.takeoutOk); put("householdSize", t.householdSize); put("allergies", t.allergies)
    put("address", t.address); put("dropoffWindow", t.dropoffWindow); put("dropoffNotes", t.dropoffNotes)
    put("createdAt", t.createdAt); put("updatedAt", t.updatedAt)
}

fun days(xs: List<LocalDate>) = JsonArray(xs.map { JsonPrimitive(it.toString()) })
fun strs(xs: List<String>) = JsonArray(xs.map { JsonPrimitive(it) })

val names = listOf(
    "Ann Lee", "Sam Ray", "  Bo  ", "", "   ", "You", "you there", "YOU", "yOu", "Mary-Jo Smith", "Call 859 555 0142",
    "Ann Lee", " Zed", "José Núñez", "Dr. Who", "Jo\tAnn", " Em Space", "Bo\u0085", "Yοu", "Kiım",
)
val dishes = listOf(
    "Beef lasagna", "Lasagna", "  ", "", "Mom's Homemade Enchiladas", "chicken enchilada", "Chicken soup", "Beef stew",
    "Pizza", "Fish tacos", "Tacos", "Lasagna, call 859-555-0142", "Gift card", "Pizza from Tony's", "THE BEST Chili",
    "Grandma's famous meatloaf", "Quick and easy stir fry", "Tomatoes", "Potato salad", "Potatoes", "Chili con carne",
    "Mac 'n' cheese", "Crème brûlée", "ÇÖRBA", "İskender kebab", "Pho bo", "Spaghetti\tBolognese", "a", "the",
    "Homemade", "Shepherd's pie", "Shepherds pie", "Dinner", "Bread (2 loaves)", "Rice & beans", "Rice and beans",
    "Pasta salad 555-123-4567", "  Soup  ", " ", " Stew ", "Bean\u0085", "Mom’s chili", "Chili’s",
    "CHILI", "chilies", "Leaves", "Berries", "Glass noodles", "Cookies & cream", "Peaches", "Tamales", "Tamale",
)
val uids = listOf("ann", "bob", "org", "u1", "", " ")
val allergies = listOf(null, "", "  ", "No peanuts", "Shellfish, call (859) 555-0142", " ")
val recipients = listOf("the Parkers", "Jo (859.555.0142)", "the Lees", "", "Ann & Bo")

fun main(args: Array<String>) {
    val rnd = java.util.Random(20261124L)
    fun <T> pick(xs: List<T>): T = xs[rnd.nextInt(xs.size)]
    val base = d("2026-01-01")

    // ---------------------------------------------------------------- scenarios
    val scenarios = ArrayList<JsonElement>()
    for (n in 0 until 160) {
        val start = base.plusDays(rnd.nextInt(400).toLong())
        val len = rnd.nextInt(24) - 3 // -3..20: a few end-before-start trains
        val end = start.plusDays(len.toLong())
        val t = MealTrain(
            id = "t1", groupId = "g1", organizerUid = "org", recipientName = pick(recipients), start = start, end = end,
            daysNeededMask = if (rnd.nextInt(5) == 0) MealTrain.ALL_DAYS else rnd.nextInt(128),
            takeoutOk = rnd.nextBoolean(), householdSize = if (rnd.nextBoolean()) null else rnd.nextInt(9),
            allergies = pick(allergies),
            address = if (rnd.nextBoolean()) "12 Elm Street" else null,
            dropoffWindow = if (rnd.nextBoolean()) "5-6 pm" else null,
            dropoffNotes = if (rnd.nextBoolean()) "Cooler on the porch, call 859-555-0142" else null,
            createdAt = rnd.nextInt(1000).toLong(), updatedAt = rnd.nextInt(1000).toLong(),
        )
        val slotCount = if (rnd.nextInt(4) == 0) 0 else rnd.nextInt(12)
        val slots = (0 until slotCount).map { i ->
            val day = start.plusDays((rnd.nextInt(maxOf(len, 0) + 7) - 3).toLong())
            val claim = if (rnd.nextInt(3) == 0) null else Claim(
                pick(uids), pick(names), pick(dishes), if (rnd.nextInt(4) == 0) ClaimKind.TAKEOUT else ClaimKind.MEAL,
                recipeId = if (rnd.nextInt(3) == 0) "r$i" else null, note = if (rnd.nextInt(3) == 0) "note $i" else null,
            )
            MealSlot("s$i", if (rnd.nextInt(8) == 0) "other" else "t1", day, claim, rnd.nextInt(100).toLong())
        }
        val today = start.plusDays((rnd.nextInt(maxOf(len, 0) + 7) - 3).toLong())
        val privUids = listOf(null, "", " ", "org", "ann", "bob", "u1", "nobody")
        val attempts = ArrayList<JsonElement>()
        repeat(10) {
            val day = if (slots.isNotEmpty() && rnd.nextInt(10) < 7) slots[rnd.nextInt(slots.size)].day
                else start.plusDays((rnd.nextInt(maxOf(len, 0) + 7) - 3).toLong())
            val vol = Claim(
                pick(uids), pick(names), pick(dishes), if (rnd.nextInt(3) == 0) ClaimKind.TAKEOUT else ClaimKind.MEAL,
                recipeId = if (rnd.nextBoolean()) "rx" else null, note = if (rnd.nextBoolean()) "nx" else null,
            )
            val now = rnd.nextInt(10000).toLong()
            val tday: LocalDate? = if (rnd.nextInt(3) != 0) null else start.plusDays((rnd.nextInt(maxOf(len, 0) + 7) - 3).toLong())
            val r = MealTrainLogic.claim(t, slots, day, vol, now, tday)
            attempts += buildJsonObject {
                put("day", day.toString()); put("claim", claimJson(vol)); put("now", now); put("today", tday?.toString())
                put("result", r.toString())
            }
        }
        val dups = ArrayList<JsonElement>()
        repeat(6) {
            val title = pick(dishes)
            val ignore: LocalDate? = if (rnd.nextBoolean()) null else slots.getOrNull(rnd.nextInt(maxOf(slots.size, 1)))?.day
            val w = MealTrainLogic.duplicateWarnings(slots, title, ignore)
            dups += buildJsonObject {
                put("title", title); put("ignoreDay", ignore?.toString()); put("result", w.toString())
                put("messages", strs(w.map { it.message }))
            }
        }
        scenarios += buildJsonObject {
            put("train", trainJson(t)); put("slots", JsonArray(slots.map { slotJson(it) })); put("today", today.toString())
            put("trainStr", t.toString()); put("slotsStr", slots.toString())
            put("needed", days(MealTrainLogic.neededDays(t, slots)))
            put("open", days(MealTrainLogic.openDays(t, slots)))
            put("upcoming", days(MealTrainLogic.upcomingOpenDays(t, slots, today)))
            put("datesInRange", days(MealTrainLogic.datesInRange(t)))
            put("maskOf", MealTrainLogic.maskOf(slots.map { it.day }))
            put("inRange", JsonArray(slots.map { JsonPrimitive(MealTrainLogic.inRange(t, it.day)) }))
            put("summary", MealTrainLogic.recipientSummary(t, slots))
            put("nudge", MealTrainLogic.nudgeText(t, slots, today))
            put("canSee", JsonArray(privUids.map { JsonPrimitive(MealTrainLogic.canSeePrivateDetails(t, slots, it)) }))
            put("visibleTo", JsonArray(listOf(null, "org", "ann", "bob").map { JsonPrimitive(MealTrainLogic.visibleTo(t, slots, it).toString()) }))
            put("canUnclaim", JsonArray(slots.map { s ->
                JsonArray(listOf("org", "ann", "bob", "", s.claim?.volunteerUid ?: "x").map { JsonPrimitive(MealTrainLogic.canUnclaim(t, s, it)) })
            }))
            put("isOpen", JsonArray(slots.map { JsonPrimitive(it.isOpen) }))
            put("claims", JsonArray(attempts))
            put("dups", JsonArray(dups))
        }
    }

    // ---------------------------------------------------------------- strings
    val keyTexts = dishes + listOf(
        "Beef Lasagnas", "Mom's Moms mom's", "MOM'S", "it's Sam's", "'s", "''ss", "Grandma's famous chili",
        "Healthy dinner with the kids", "A meal", "an apple", "The   Best\t\tEver   Soup", "chicken enchiladas",
        "Kelvin Kale", "ſoup", "İ", "ı", "STRAẞE", "ﬁsh tacos", "Σοῦπα ΟΔΟΣ", "Борщ", "スープ", "🍲 soup",
        "x\uD800y", "Pot pie, chicken", "chicken-pot-pie", "Chicken Pot Pies", "children's menu", "Cherries jubilee",
        "Bus", "Gas", "Glasses", "Dishes", "Boxes", "Knives", "Halves", "Loaves", "Mangoes", "Heroes", "Tomatos",
    )
    val dishKeys = JsonArray(keyTexts.map { s -> buildJsonObject { put("text", s); put("key", strs(MealTrainLogic.dishKey(s).toList())) } })

    val phoneTexts = listOf(
        "call 859-555-0142", "859.555.0142", "(859) 555-0142", "(859)555-0142", "+1 859 555 0142", "+18595550142",
        "1-859-555-0142", "18595550142", "8595550142", "859555014", "85955501423", "x8595550142y", "a859-555-0142b",
        "phone: 859 555 0142.", "859 555 0142", "859\t555\t0142", "859\n555\n0142", "859\u000B555\u000B0142",
        "859  555 0142", "859--555-0142", "+1(859)555-0142", "+1 (859) 555-0142", "1 (859) 555.0142",
        "call 859-555-0142 or 606-555-0199", "12345678901234", "٨٥٩٥٥٥٠١٤٢", "８５９５５５０１４２", "859-555-0142x",
        "4859-555-0142", "859-555-01425", "+44 20 7946 0958", "555-0142", "(859 555-0142", "859) 555-0142",
        "Lasagna, call 859-555-0142", "Jo (859.555.0142)", "Shellfish, call (859) 555-0142", "", "no numbers here",
        "+1-800-555-1212 and 1.800.555.1212", "2026-03-04", "1234-567-8901", "x+1 859 555 0142", "11 859 555 0142",
        "😀859-555-0142😀", "859 555 0142", "\r\n859\r555\r0142\r\n",
    )
    val phones = JsonArray(phoneTexts.map { s -> buildJsonObject { put("text", s); put("out", MealTrainLogic.stripPhoneNumbers(s)) } })

    val dayList = ArrayList<LocalDate>()
    run { var x = d("2025-12-25"); while (!x.isAfter(d("2027-01-10"))) { dayList += x; x = x.plusDays(1) } }
    dayList += listOf(d("2000-02-29"), d("1999-12-31"), d("2100-03-01"), d("1970-01-01"), d("0001-01-01"), d("9999-12-31"))
    val longDays = JsonArray(dayList.map { x -> buildJsonObject { put("day", x.toString()); put("short", MealTrainLogic.shortDay(x)); put("long", MealTrainLogic.longDay(x)) } })

    // ---------------------------------------------------------------- zones
    val zoneIds = listOf(
        "America/New_York", "UTC", "Europe/London", "Australia/Sydney", "Asia/Kolkata", "America/Sao_Paulo",
        "Pacific/Auckland", "America/Santiago", "Australia/Lord_Howe", "Europe/Dublin", "America/Chicago",
        "America/Los_Angeles", "America/Phoenix", "Asia/Tehran", "Pacific/Chatham", "Europe/Berlin",
    )
    val zoneRows = ArrayList<JsonElement>()
    for (zid in zoneIds) {
        val zone = ZoneId.of(zid)
        val millis = ArrayList<JsonElement>()
        val strsOut = ArrayList<JsonElement>()
        var x = d("2026-01-01")
        while (!x.isAfter(d("2027-12-31"))) {
            val r = MealTrainLogic.reminderTimes(MealSlot("s", "t1", x, Claim("u", "n", "Soup")), zone)
            millis.add(JsonArray(r.map { JsonPrimitive(it.epochMillis) }))
            if (x.dayOfMonth == 1 || x.dayOfMonth == 15) strsOut += JsonPrimitive(x.toString() + "|" + r.toString())
            x = x.plusDays(1)
        }
        val trans = zone.rules.transitionRules.map { it.toString() }
        zoneRows += buildJsonObject { put("zone", zid); put("millis", JsonArray(millis)); put("strings", JsonArray(strsOut)); put("rules", strs(trans)) }
    }

    // ZonedDateTime.of resolution in gaps and overlaps (what the Dart stand-in must reproduce).
    val zdtCases = listOf(
        Triple("America/New_York", "2026-03-08", "02:30"), Triple("America/New_York", "2026-03-08", "02:00"),
        Triple("America/New_York", "2026-03-08", "03:00"), Triple("America/New_York", "2026-03-08", "01:59:59"),
        Triple("America/New_York", "2026-11-01", "01:30"), Triple("America/New_York", "2026-11-01", "01:00"),
        Triple("America/New_York", "2026-11-01", "02:00"), Triple("America/New_York", "2026-11-01", "00:59:59"),
        Triple("Europe/London", "2026-03-29", "01:30"), Triple("Europe/London", "2026-10-25", "01:30"),
        Triple("Australia/Sydney", "2026-10-04", "02:30"), Triple("Australia/Sydney", "2026-04-05", "02:30"),
        Triple("America/Santiago", "2026-09-06", "00:30"), Triple("America/Santiago", "2026-04-04", "23:30"),
        Triple("Australia/Lord_Howe", "2026-10-04", "02:15"), Triple("Australia/Lord_Howe", "2026-04-05", "01:45"),
        Triple("Europe/Dublin", "2026-03-29", "01:30"), Triple("Europe/Dublin", "2026-10-25", "01:30"),
        Triple("Pacific/Chatham", "2026-09-27", "02:50"), Triple("UTC", "2026-03-08", "02:30"),
        Triple("Asia/Kolkata", "2026-03-08", "02:30"),
    )
    val zdts = JsonArray(zdtCases.map { (z, dd, tt) ->
        val zdt = ZonedDateTime.of(d(dd), LocalTime.parse(tt), ZoneId.of(z))
        buildJsonObject {
            put("zone", z); put("date", dd); put("time", tt); put("str", zdt.toString()); put("epochSecond", zdt.toEpochSecond())
            put("local", zdt.toLocalDateTime().toString()); put("hour", zdt.hour)
        }
    })
    val offsetZones = listOf("+05:30", "-04:00", "Z", "+14:00", "-12:00", "+05:45")
    val offsetRows = JsonArray(offsetZones.map { z ->
        val r = MealTrainLogic.reminderTimes(MealSlot("s", "t1", d("2026-03-04"), Claim("u", "n", "Soup")), ZoneOffset.of(z))
        buildJsonObject { put("zone", z); put("str", r.toString()); put("millis", JsonArray(r.map { JsonPrimitive(it.epochMillis) })) }
    })

    // upcomingReminders around each boundary.
    val ny = ZoneId.of("America/New_York")
    val upSlot = MealSlot("s", "t1", d("2026-03-08"), Claim("u", "n", "Soup"))
    val upRows = ArrayList<JsonElement>()
    for (r in MealTrainLogic.reminderTimes(upSlot, ny)) for (delta in listOf(-1L, 0L, 1L)) {
        val now = r.epochMillis + delta
        upRows += buildJsonObject { put("now", now); put("kinds", strs(MealTrainLogic.upcomingReminders(upSlot, ny, now).map { it.kind.name })) }
    }

    // Exact toStrings of every type.
    val c = Claim("ann", "Ann Lee", "Beef lasagna")
    val s = MealSlot("s4", "t1", d("2026-03-04"), c, 5)
    val toStrings = buildJsonObject {
        put("claim", c.toString())
        put("claimFull", Claim("a", "B", "C", ClaimKind.TAKEOUT, "r1", "n1").toString())
        put("slot", s.toString())
        put("slotOpen", MealSlot("a", "t1", d("2026-03-02")).toString())
        put("train", MealTrain("t1", "g1", "org", "the Parkers", d("2026-03-02"), d("2026-03-06")).toString())
        put("claimed", ClaimResult.Claimed(s).toString())
        put("outsideRange", ClaimResult.OutsideRange.toString())
        put("notNeeded", ClaimResult.NotNeeded.toString())
        put("pastDay", ClaimResult.PastDay.toString())
        put("alreadyClaimed", ClaimResult.AlreadyClaimed("Sam Ray").toString())
        put("takeoutNotAllowed", ClaimResult.TakeoutNotAllowed.toString())
        put("missingDish", ClaimResult.MissingDish.toString())
        put("noSlot", ClaimResult.NoSlot.toString())
        put("warning", DuplicateWarning(d("2026-03-03"), "Lasagna").toString())
        put("reminderNy", MealReminder(MealReminder.Kind.DAY_BEFORE, ZonedDateTime.of(d("2026-03-03"), LocalTime.of(18, 0), ny)).toString())
        put("reminderUtc", MealReminder(MealReminder.Kind.MORNING_OF, ZonedDateTime.of(d("2026-03-04"), LocalTime.of(8, 0), ZoneId.of("UTC"))).toString())
        put("kinds", strs(ClaimKind.entries.map { it.name } + MealReminder.Kind.entries.map { it.name }))
        put("times", strs(listOf(MealTrainLogic.DAY_BEFORE_TIME.toString(), MealTrainLogic.MORNING_OF_TIME.toString(), LocalTime.of(7, 5, 3).toString())))
        put("allDays", MealTrain.ALL_DAYS)
        put("masks", JsonArray(DayOfWeek.entries.map { JsonPrimitive(MealTrainLogic.maskBit(it)) }))
    }

    val out = buildJsonObject {
        put("about", "Written by MtProbe.kt against the real MealTrain.kt (kotlinc 2.4.21, JDK 21.0.13, kotlin-stdlib 2.4.21).")
        put("toStrings", toStrings)
        put("scenarios", JsonArray(scenarios))
        put("dishKeys", dishKeys)
        put("phones", phones)
        put("days", longDays)
        put("zones", JsonArray(zoneRows))
        put("zdts", zdts)
        put("offsets", offsetRows)
        put("upcoming", JsonArray(upRows))
    }
    File(args[0]).writeText(out.toString(), Charsets.UTF_8)
    println("ok " + scenarios.size)
}
