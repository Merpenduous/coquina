import json, io
d = json.load(io.open('kotlin_out.json', encoding='utf-8'))
gen = ("Written by the real Kotlin sources (domain/tidy/RecipeTextGuard.kt and domain/RecipePhotos.kt, compiled read-only "
       "with kotlin-compiler-embeddable 2.4.21, run with kotlin-stdlib 2.4.21 on JDK 21.0.13, Windows 11) on 2026-11-24.")
guard = {"generatedBy": gen,
         "about": ("texts: RecipeNumbers.plain / RecipeNumbers.of (value as Double.toString, unit, word; or the name of the "
                   "exception Kotlin threw) / FoodClaims.of. pairs: RecipeNumbers.same (or the exception), FoodClaims.same, "
                   "FoodClaims.adds. misspelled: [word, unit, RecipeNumbers.misspelled, RecipeNumbers.editDistance(word, unit)]."),
         "texts": d["texts"], "pairs": d["pairs"], "misspelled": d["misspelled"]}
photos = {"generatedBy": gen,
          "about": "RecipePhotos.isLocal and RecipePhotos.fileOf(photo)?.path. The paths are java.io.File's on Windows (WinNTFileSystem).",
          "jvmOs": "windows",
          "photos": d["photos"]}
def dump(obj, path):
    s = json.dumps(obj, ensure_ascii=True, indent=1)
    io.open(path, 'w', encoding='utf-8', newline='\n').write(s + '\n')
dump(guard, 'recipe_text_guard_kotlin.json')
dump(photos, 'recipe_photos_kotlin.json')
print(len(d["texts"]), len(d["pairs"]), len(d["misspelled"]), len(d["photos"]))
