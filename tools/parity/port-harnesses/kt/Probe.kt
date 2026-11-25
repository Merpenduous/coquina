package probe

import digital.bluegrass.coquina.domain.model.*
import kotlinx.serialization.KSerializer
import kotlinx.serialization.json.Json

private val room = Json { ignoreUnknownKeys = true; encodeDefaults = false }
private val full = Json { ignoreUnknownKeys = true; encodeDefaults = true }

private fun <T> show(name: String, s: KSerializer<T>, v: T) {
    println("ROOM $name ${room.encodeToString(s, v)}")
    println("FULL $name ${full.encodeToString(s, v)}")
}

private fun <T> dec(name: String, s: KSerializer<T>, text: String) {
    val out = try { room.decodeFromString(s, text).toString() } catch (e: Exception) { "ERR " + e.javaClass.simpleName }
    println("DEC $name $text -> $out")
}

fun main() {
    show("amount1", Amount.serializer(), Amount(1.0))
    show("amount2", Amount.serializer(), Amount(1.0E7, 0.0001))
    show("amount3", Amount.serializer(), Amount(-0.0, 2.5))
    show("ing1", Ingredient.serializer(), Ingredient("2 eggs"))
    show("ing2", Ingredient.serializer(), Ingredient("1 1/2 cups flour, sifted", Amount(1.5), MeasureUnit.CUP, null, "flour", "sifted", "For the cake"))
    show("ing3", Ingredient.serializer(), Ingredient("3 cloves garlic", Amount(3.0, 4.0), null, "cloves", "garlic"))
    show("step1", Step.serializer(), Step("Mix."))
    show("step2", Step.serializer(), Step("Bake 10 to 12 min.", "Bake", listOf(0, 2), "flour, oats", listOf("10 to 12 min")))
    show("recipe1", Recipe.serializer(), Recipe(id = "r1", title = "Soup"))
    show("recipe2", Recipe.serializer(), Recipe(
        id = "r2", title = "Frittata", description = "Eggs \"and\" greens\n", photo = "https://x.test/p.jpg", photoRef = "users/u/recipes/r2/abc.jpg",
        prepMinutes = 10, cookMinutes = 20, totalMinutes = null, servings = 4, yieldText = "Makes 8 wedges", sourceUrl = "https://x.test/f",
        sourceName = "X", ingredients = listOf(Ingredient("6 eggs", Amount(6.0), name = "eggs")), steps = listOf(Step("Whisk.", ingredientRefs = listOf(0))),
        simplifiedSteps = listOf(Step("Whisk and bake.", detail = "eggs")), tags = listOf("Breakfast", "Quick"), courses = listOf(Course.LUNCH, Course.BREAKFAST, Course.LUNCH),
        favorite = true, rating = 5, notes = "Good", boxId = "group-1", cookedCount = 3, createdAt = 1700000000000, updatedAt = 1700000000001,
    ))
    show("recipe3", Recipe.serializer(), Recipe(id = "r3", title = "Empty simplified", simplifiedSteps = emptyList()))
    show("box", Box.serializer(), Box("b1", "Family", true))
    show("pantry1", PantryItem.serializer(), PantryItem("p1", "Salt"))
    show("pantry2", PantryItem.serializer(), PantryItem("p2", "Flour", PantryCategory.BAKING, PantryLevel.HALF, "About half", 2, 99))
    show("pantry3", PantryItem.serializer(), PantryItem("p3", "Milk", PantryCategory.FRIDGE, PantryLevel.LOW, fraction = 0.25))
    show("pantry4", PantryItem.serializer(), PantryItem("p4", "Oil", level = PantryLevel.OUT, fraction = 0.0))
    show("plan1", PlanEntry.serializer(), PlanEntry("e1", 20000, PlanKind.NOTE, "Pizza night"))
    show("plan2", PlanEntry.serializer(), PlanEntry("e2", -3, PlanKind.RECIPE, "Soup", "r1", 6, "double it", true, MealSlot.SNACK))
    show("grocery1", GroceryItem.serializer(), GroceryItem("g1", "egg", "Eggs"))
    show("grocery2", GroceryItem.serializer(), GroceryItem("g2", "roma tomato", "Roma tomatoes", Amount(4.5, 6.0), MeasureUnit.LB, null, AisleCategory.PRODUCE,
        listOf("Salsa", "Soup"), true, true, "From your pantry: low", listOf("plan:e2", "recipe:r1")))
    show("cook1", CookLog.serializer(), CookLog("c1", "r1", 1700000000000))
    show("cook2", CookLog.serializer(), CookLog("c2", "r1", 1700000000000, 4, "Great", "/data/p.jpg"))

    dec("ingName", Ingredient.serializer(), """{"raw":"2 eggs"}""")
    dec("ingNullName", Ingredient.serializer(), """{"raw":"2 eggs","name":null}""")
    dec("ingBadUnit", Ingredient.serializer(), """{"raw":"x","unit":"PINCH"}""")
    dec("ingLowerUnit", Ingredient.serializer(), """{"raw":"x","unit":"cup"}""")
    dec("amountInt", Amount.serializer(), """{"min":2,"max":3}""")
    dec("amountQuoted", Amount.serializer(), """{"min":"2.5"}""")
    dec("amountMissing", Amount.serializer(), """{"max":3.0}""")
    dec("recipeIntDouble", Recipe.serializer(), """{"id":"r","title":"t","servings":4.0}""")
    dec("recipeIntQuoted", Recipe.serializer(), """{"id":"r","title":"t","servings":"4"}""")
    dec("recipeNullTags", Recipe.serializer(), """{"id":"r","title":"t","tags":null}""")
    dec("recipeNullFavorite", Recipe.serializer(), """{"id":"r","title":"t","favorite":null}""")
    dec("recipeNullCourses", Recipe.serializer(), """{"id":"r","title":"t","courses":null}""")
    dec("recipeCourseNumber", Recipe.serializer(), """{"id":"r","title":"t","courses":["LUNCH",3]}""")
    dec("recipeCourseNull", Recipe.serializer(), """{"id":"r","title":"t","courses":["LUNCH",null]}""")
    dec("recipeMissingTitle", Recipe.serializer(), """{"id":"r"}""")
    dec("recipeBigInt", Recipe.serializer(), """{"id":"r","title":"t","cookedCount":3000000000}""")
    dec("recipeLongCreated", Recipe.serializer(), """{"id":"r","title":"t","createdAt":3000000000000}""")
    dec("recipeTagNumber", Recipe.serializer(), """{"id":"r","title":"t","tags":["a",1]}""")
    dec("pantryLevelOnly", PantryItem.serializer(), """{"id":"p","name":"Salt","level":"LOW"}""")
    dec("pantryFractionOnly", PantryItem.serializer(), """{"id":"p","name":"Salt","fraction":0.5}""")
    dec("pantryFractionInt", PantryItem.serializer(), """{"id":"p","name":"Salt","fraction":1}""")
    dec("pantryBadLevel", PantryItem.serializer(), """{"id":"p","name":"Salt","level":"EMPTY"}""")
    dec("planMissingKind", PlanEntry.serializer(), """{"id":"p","epochDay":1,"title":"x"}""")
    dec("planEpochDouble", PlanEntry.serializer(), """{"id":"p","epochDay":1.5,"kind":"NOTE","title":"x"}""")
    dec("boxMissing", Box.serializer(), """{"id":"b","name":"n"}""")
    dec("cookNullRating", CookLog.serializer(), """{"id":"c","recipeId":"r","cookedAt":5,"rating":null}""")
    dec("groceryUnknownKey", GroceryItem.serializer(), """{"id":"g","key":"k","name":"n","sortOrder":3,"isDeleted":false}""")
    println("TOSTR " + Recipe(id = "r1", title = "Soup", ingredients = listOf(Ingredient("1 cup x", Amount(1.0), MeasureUnit.CUP)), courses = listOf(Course.SNACKS)))
    println("TOSTR " + PantryItem("p", "Salt", level = PantryLevel.HALF))
    println("TOSTR " + PlanEntry("e", 1, PlanKind.RECIPE, "Soup", course = MealSlot.SNACK))
    println("TOSTR " + GroceryItem("g", "k", "n", Amount(1.0E7)))
    println("TOSTR " + Box("b", "n", false) + " " + CookLog("c", "r", 5))
    println("RECON " + PantryItem("p", "Salt", level = PantryLevel.LOW, fraction = 0.9).reconciled() + " | " + PantryItem("p", "Salt", fraction = 1.2).reconciled() + " | " + PantryItem("p", "Salt").withFraction(0.30000000004) + " | " + PantryItem("p", "Salt").withLevel(PantryLevel.HALF))
    println("CLAMP " + listOf(Double.NaN, -0.5, 0.0, 0.3335, 0.6665, 0.0005, 0.0015, 1.5, 0.12345).map { PantryFraction.clamp(it) })
    println("EFFECTIVE " + listOf(Recipe(id = "a", title = "a").effectiveTotalMinutes, Recipe(id = "a", title = "a", prepMinutes = 5).effectiveTotalMinutes, Recipe(id = "a", title = "a", prepMinutes = 5, cookMinutes = 7).effectiveTotalMinutes, Recipe(id = "a", title = "a", prepMinutes = 5, totalMinutes = 3).effectiveTotalMinutes))
    println("AMOUNT " + Amount(1.0, 1.0).isRange + " " + Amount(1.0, 2.0).isRange + " " + Amount(1.0).isRange + " " + Amount(1.5, 2.0).times(3.0) + " " + (Amount(0.0) == Amount(-0.0)) + " " + (Amount(Double.NaN) == Amount(Double.NaN)))
    println("LEVEL " + PantryLevel.entries.map { "${it.next()}/${it.topFraction}" } + " " + listOf(4, 3, 2, 1, 0, -1).map { PantryLevel.ofBars(it) } + " " + listOf(0.67, 0.6666666666666666, 0.6666666666666667, 0.34, 0.3333333333333333, 0.001, 0.0, -1.0).map { PantryLevel.ofFraction(it) })
}
