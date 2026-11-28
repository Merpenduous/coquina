// Port of ui/Nav.kt's `Routes` (type-safe routes) and `FeedbackScreens`, as go_router locations.

/// Every destination, as the location to `context.go` / `context.push`. Each Kotlin route class is one path here;
/// its arguments are path segments (required) or query parameters (optional), percent-encoded.
abstract final class Routes {
  // The five tabs (a StatefulShellRoute: each keeps its own state, as Kotlin's saveState/restoreState).
  static const String library = '/library';
  static const String plan = '/plan';
  static const String pantry = '/pantry';
  static const String grocery = '/grocery';
  static const String groups = '/groups';

  static String importLink([String? url]) => _q('/import-link', <String, String?>{'url': url});
  static const String writeOwn = '/write-own';

  /// Todd's change (1.0.17): the in-app browser, opened only from Import a recipe ([url] = a link already typed there).
  static String browse([String? url]) => _q('/browse', <String, String?>{'url': url});

  /// Fable-pass fix: Write my own with [text] already in "Paste it all" (text shared in with no link in it).
  static String writeOwnText(String text) => _q(writeOwn, <String, String?>{'text': text});

  /// [editing] = the draft is a saved recipe being edited: Save goes back to its detail page. [fromBrowser] (Todd's
  /// change, 1.0.17) = Save goes back to the browser with the new recipe's id.
  static String check(String draftKey, {bool editing = false, bool fromBrowser = false}) => _q('/check/${_e(draftKey)}',
      <String, String?>{'editing': editing ? 'true' : null, 'from': fromBrowser ? 'browser' : null});
  static String detail(String id) => '/recipe/${_e(id)}';

  /// Todd's change (1.0.21): "Adapt to my preferences" for recipe [id] (saves a new copy).
  static String adapt(String id) => '/recipe/${_e(id)}/adapt';
  /// [simplified] = open on the simplified steps (Todd 1.0.3: Cook mode opens the view the recipe page shows).
  static String cooking(String id, {int servings = 0, bool simplified = false}) => _q('/cook/${_e(id)}',
      <String, String?>{'servings': servings == 0 ? null : '$servings', 'view': simplified ? 'simplified' : null});
  static const String starter = '/starter';

  /// Todd's change (1.0.10): Snap a recipe ([mode] handwritten or cookbook).
  static String snap(String mode) => _q('/snap', <String, String?>{'mode': mode});

  /// Todd's change (1.0.10): the ideas board.
  static const String ideas = '/ideas';

  /// Family (2026-11-27): Settings > Family ([code] from an invite link), and a family recipe you don't have.
  static String family([String? code]) => _q('/family', <String, String?>{'code': code});
  static String familyRecipe(String id) => '/family-recipe/${_e(id)}';

  /// Todd's change (1.0.4): the recipes the pantry covers, and the ones a thing or two short.
  static const String canMake = '/pantry-can-make';

  /// Welcome / first run. Start destination while settings.firstRunDone is false.
  static const String firstRun = '/first-run';
  static const String account = '/account';
  static const String plus = '/plus';

  /// 1.0.13: the Advanced features example (made ahead; no AI).
  static const String advancedDemo = '/advanced-example';
  static const String mealTrains = '/meal-trains';
  static String mealTrainDetail(String trainId) => '/meal-trains/${_e(trainId)}';
  static String mealTrainCreate([String? groupId]) => _q('/meal-train-new', <String, String?>{'groupId': groupId});
  static String mealTrainSummary(String trainId) => '/meal-trains/${_e(trainId)}/summary';

  /// Shop the list: Todd's change (1.0.13) made it the list of stores (was "Shop at Meijer", one item at a time).
  static const String shopMode = '/shop-mode';

  /// M2-groups: one group, and one recipe shared into a group box.
  static String groupDetail(String groupId) => '/group/${_e(groupId)}';
  static String groupRecipe(String groupId, String recipeId) => '/group/${_e(groupId)}/recipe/${_e(recipeId)}';

  /// Recipe Keeper export preview + import; [uri] = the zip (null = "no file").
  static String importRecipeKeeper([String? uri]) => _q('/import-recipe-keeper', <String, String?>{'uri': uri});

  /// Import from any file (0.2.13); [uri] = a picked or shared file, null = start with "Choose a file".
  static String importFile([String? uri]) => _q('/import-file', <String, String?>{'uri': uri});

  /// Cook Together: the host's progress view, and Cook mode on a session's recipe.
  static String cookTogetherHost(String groupId, String sessionId) =>
      '/cook-together/${_e(groupId)}/${_e(sessionId)}/host';
  static String cookTogetherCook(String groupId, String sessionId) =>
      '/cook-together/${_e(groupId)}/${_e(sessionId)}/cook';

  /// Tidy up: the list of options, and one option ([tool] = a TidyTool name).
  static const String tidyUp = '/tidy-up';
  static String tidyUpTool(String tool) => '/tidy-up/${_e(tool)}';

  /// The tab locations in bottom-bar order (branch index = position).
  static const List<String> tabs = <String>[library, plan, pantry, grocery, groups];

  static String _e(String s) => Uri.encodeComponent(s);

  static String _q(String path, Map<String, String?> params) {
    final Map<String, String> set = <String, String>{
      for (final MapEntry<String, String?> e in params.entries)
        if (e.value != null) e.key: e.value!,
    };
    return set.isEmpty ? path : Uri(path: path, queryParameters: set).toString();
  }
}

/// The `screen` each destination sends with feedback (each well under FeedbackLimits.screenMax = 100).
abstract final class FeedbackScreens {
  static const String recipes = 'Recipes';
  static const String plan = 'Plan';
  static const String pantry = 'Pantry';
  static const String list = 'List';
  static const String groups = 'Groups';
  static const String recipe = 'Recipe';
  static const String cookMode = 'Cook mode';
  static const String checkRecipe = 'Check the recipe';
  static const String editRecipe = 'Edit the recipe';
  static const String importLink = 'Import a recipe';
  static const String writeOwn = 'Write my own';
  static const String pantryStarter = 'Pantry starter';
  static const String welcome = 'Welcome';
  static const String welcomeSignIn = 'Welcome (sign in)';
  static const String welcomeStarter = 'Welcome (pantry starter)';
  static const String welcomeSamples = 'Welcome (sample recipes)';
  static const String settings = 'Settings';
  // 1.0.13: the Plus screen became Advanced features (packs).
  static const String plus = 'Advanced features';
  static const String advancedDemo = 'Advanced features example';
  static const String mealTrains = 'Meal trains';
  static const String mealTrain = 'Meal train';
  static const String newMealTrain = 'New meal train';
  static const String mealTrainSummary = 'Meal train summary';
  static const String recipeKeeper = 'Recipe Keeper import';
  static const String importFile = 'Import from a file';
  static const String shopMode = 'Shop mode';
  static const String group = 'Group';
  static const String groupRecipe = 'Group recipe';
  static const String cookTogetherHost = 'Cook Together (host)';
  static const String cookTogetherCook = 'Cook Together (cooking)';
  static const String tidyUp = 'Tidy up';
  static const String tidyOrganize = 'Tidy up (organize)';
  static const String tidyClean = 'Tidy up (clean up)';
  static const String tidyDuplicates = 'Tidy up (duplicates)';
  static const String tidyPantry = 'Tidy up (pantry)';
  static const String tidyEverything = 'Tidy up (everything)';
  static const String canMake = 'You can make';
  static const String ideas = 'Ideas';
  static const String snap = 'Snap a recipe';
  static const String browse = 'Browse';

  /// Todd's change (1.0.21).
  static const String adapt = 'Adapt to my preferences';

  static const List<String> all = <String>[
    recipes, plan, pantry, list, groups, recipe, cookMode, checkRecipe, editRecipe, importLink, writeOwn, //
    pantryStarter, welcome, welcomeSignIn, welcomeStarter, welcomeSamples, settings, plus, advancedDemo, mealTrains, mealTrain,
    newMealTrain, mealTrainSummary, recipeKeeper, importFile, shopMode, group, groupRecipe, cookTogetherHost,
    cookTogetherCook, tidyUp, tidyOrganize, tidyClean, tidyDuplicates, tidyPantry, canMake, ideas, snap, browse,
    adapt, tidyEverything,
  ];
}
