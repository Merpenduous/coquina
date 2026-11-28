// The graph half of ui/Nav.kt's RecipeNavHost, as a GoRouter. Each Kotlin `composable<Route>` is one GoRoute here,
// wrapped in [Chrome] with its FeedbackScreens name, and its callbacks wired to navigation as Nav.kt wires them. A
// later chunk replaced its placeholder builder with its screen and kept the wiring here (the screen file never
// navigates by itself). Phase 5e: every route builds its real screen; no placeholder is left.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../grocery/barcode_scan_screen.dart';
import '../family/family_screen.dart';
import '../account/account_screen.dart';
import '../add/browser/browser_screen.dart';
import '../add/check_screen.dart';
import '../add/snap/snap_screen.dart';
import '../../domain/snap/snap.dart';
import '../add/drafts.dart';
import '../add/import_link_screen.dart';
import '../add/write_own_screen.dart';
import '../common/feature_flags.dart';
import '../cooking/cooking_screen.dart';
import '../cooktogether/cook_together_cook_screen.dart';
import '../cooktogether/cook_together_host_screen.dart';
import '../detail/adapt_screen.dart';
import '../detail/detail_screen.dart';
import '../firstrun/welcome_screen.dart';
import '../../domain/model/models.dart';
import '../grocery/grocery_screen.dart';
import '../grocery/shop_stores_screen.dart';
import '../groups/group_detail_screen.dart';
import '../groups/group_recipe_screen.dart';
import '../groups/groups_screen.dart';
import '../ideas/ideas_screen.dart';
import '../importfile/import_file_screen.dart';
import '../importfile/recipe_keeper_screen.dart';
import '../library/library_screen.dart';
import '../mealtrain/meal_train_create_screen.dart';
import '../mealtrain/meal_train_detail_screen.dart';
import '../mealtrain/meal_train_list_screen.dart';
import '../mealtrain/meal_train_summary_screen.dart';
import '../pantry/can_make_screen.dart';
import '../pantry/pantry_screen.dart';
import '../pantry/starter_screen.dart';
import '../plan/plan_screen.dart';
import '../plus/plus_screen.dart';
import '../tidy/ai_tidy_screen.dart';
import '../tidy/local_tidy_screen.dart';
import '../tidy/tidy_everything_screen.dart';
import '../tidy/tidy_up_screen.dart';
import 'chrome.dart';
import 'routes.dart';
import 'tab_scaffold.dart';

/// The start destination decided once at launch (Kotlin: decided once and kept so the graph's start never changes
/// under the back stack): [Routes.library] once first run is done, otherwise [Routes.firstRun].
String startLocation({required bool firstRunDone}) => firstRunDone ? Routes.library : Routes.firstRun;

/// Builds the app's router starting at [initialLocation] (tests pass any route, as Kotlin tests pass
/// `startDestination`).
GoRouter buildRouter({required String initialLocation}) => GoRouter(
      initialLocation: initialLocation,
      routes: <RouteBase>[
        StatefulShellRoute.indexedStack(
          builder: (BuildContext context, GoRouterState state, StatefulNavigationShell shell) =>
              TabScaffold(shell: shell),
          branches: <StatefulShellBranch>[
            StatefulShellBranch(
              routes: <RouteBase>[
                GoRoute(
                  path: Routes.library,
                  builder: (BuildContext context, GoRouterState state) => Chrome(
                    screen: FeedbackScreens.recipes,
                    child: LibraryScreen(
                      onOpenRecipe: (String id) => context.push(Routes.detail(id)),
                      onImportLink: () => context.push(Routes.importLink()),
                      onWriteOwn: () => context.push(Routes.writeOwn),
                      onOpenAccount: () => context.push(Routes.account),
                      onOpenGroupRecipe: (String g, String r) => context.push(Routes.groupRecipe(g, r)),
                      onImportFile: () => pushSingleTop(context, Routes.importFile()),
                      onOpenTidyUp: () => context.push(Routes.tidyUp),
                      onSnap: (String mode) => context.push(Routes.snap(mode)),
                    ),
                  ),
                ),
              ],
            ),
            StatefulShellBranch(
              routes: <RouteBase>[
                GoRoute(
                  path: Routes.plan,
                  builder: (BuildContext context, GoRouterState state) => Chrome(
                    screen: FeedbackScreens.plan,
                    child: PlanScreen(
                      onOpenRecipe: (String id) => unawaited(openPlanRecipe(context, id)),
                      onOpenList: () => StatefulNavigationShell.of(context).goBranch(Routes.tabs.indexOf(Routes.grocery)),
                    ),
                  ),
                ),
              ],
            ),
            _tabRoute(
              Routes.pantry,
              (BuildContext context, GoRouterState state) => Chrome(
                screen: FeedbackScreens.pantry,
                child: PantryScreen(
                  onOpenStarter: () => context.push(Routes.starter),
                  onOpenCanMake: () => context.push(Routes.canMake),
                  onScan: () => context.push('/scan-pantry'),
                ),
              ),
            ),
            _tabRoute(
              Routes.grocery,
              (BuildContext context, GoRouterState state) => Chrome(
                screen: FeedbackScreens.list,
                // Todd's change (1.0.13): Shop the list opens the list of stores; the one picked shows here.
                child: GroceryScreen(
                  onShopMode: () => context.push<String>(Routes.shopMode),
                  onScan: () => context.push('/scan-grocery'),
                ),
              ),
            ),
            _tabRoute(
              Routes.groups,
              (BuildContext context, GoRouterState state) => Chrome(
                screen: FeedbackScreens.groups,
                child: GroupsScreen(
                  // Todd's change (1.0.2): no way in while meal trains are parked (the routes stay registered).
                  onOpenMealTrains: kMealTrainsEnabled ? () => context.push(Routes.mealTrains) : null,
                  onOpenAccount: () => context.push(Routes.account),
                  onOpenGroup: (String id) => context.push(Routes.groupDetail(id)),
                ),
              ),
            ),
          ],
        ),
        GoRoute(
          path: '/cook-together/:groupId/:sessionId/host',
          builder: (BuildContext context, GoRouterState state) {
            final String g = state.pathParameters['groupId']!;
            final String s = state.pathParameters['sessionId']!;
            return Chrome(
              screen: FeedbackScreens.cookTogetherHost,
              child: CookTogetherHostScreen(
                key: ValueKey<String>('ct-host-$g-$s'),
                groupId: g,
                sessionId: s,
                onBack: () => popBack(context),
                onCookAlong: (String g, String s) => context.push(Routes.cookTogetherCook(g, s)),
              ),
            );
          },
        ),
        GoRoute(
          path: '/cook-together/:groupId/:sessionId/cook',
          builder: (BuildContext context, GoRouterState state) {
            final String g = state.pathParameters['groupId']!;
            final String s = state.pathParameters['sessionId']!;
            return Chrome(
              screen: FeedbackScreens.cookTogetherCook,
              child: CookTogetherCookScreen(
                key: ValueKey<String>('ct-cook-$g-$s'),
                groupId: g,
                sessionId: s,
                onClose: () => popBack(context),
              ),
            );
          },
        ),
        GoRoute(
          path: '/group/:groupId',
          builder: (BuildContext context, GoRouterState state) {
            final String g = state.pathParameters['groupId']!;
            return Chrome(
              screen: FeedbackScreens.group,
              child: GroupDetailScreen(
                key: ValueKey<String>('group-$g'),
                groupId: g,
                onBack: () => popBack(context),
                onOpenCookHost: (String g, String s) => context.push(Routes.cookTogetherHost(g, s)),
                onJoinCooking: (String g, String s) => context.push(Routes.cookTogetherCook(g, s)),
              ),
            );
          },
        ),
        GoRoute(
          path: '/group/:groupId/recipe/:recipeId',
          builder: (BuildContext context, GoRouterState state) {
            final String g = state.pathParameters['groupId']!;
            final String r = state.pathParameters['recipeId']!;
            return Chrome(
              screen: FeedbackScreens.groupRecipe,
              child: GroupRecipeScreen(
                key: ValueKey<String>('group-recipe-$g-$r'),
                groupId: g,
                recipeId: r,
                onBack: () => popBack(context),
                onOpenOwn: (String id) => context.pushReplacement(Routes.detail(id)),
              ),
            );
          },
        ),
        GoRoute(
          path: '/import-link',
          builder: (BuildContext context, GoRouterState state) => Chrome(
            screen: FeedbackScreens.importLink,
            child: ImportLinkScreen(
              key: ValueKey<String>('import-${state.uri.queryParameters['url'] ?? ''}'),
              initialUrl: state.uri.queryParameters['url'],
              onClose: () => popBack(context),
              onImported: (String key) => context.pushReplacement(Routes.check(key)),
              onWriteOwn: () => context.pushReplacement(Routes.writeOwn),
              // Todd's change (1.0.17): the browser's only way in.
              onBrowse: (String? url) => context.push(Routes.browse(url)),
            ),
          ),
        ),
        GoRoute(
          path: '/browse',
          builder: (BuildContext context, GoRouterState state) => Chrome(
            screen: FeedbackScreens.browse,
            // Todd's change (1.0.17): the in-app browser. Check comes back here with the saved id (Saved, Open recipe /
            // Keep browsing); the fallbacks open on top, so Back returns to the page.
            child: BrowserScreen(
              initialUrl: state.uri.queryParameters['url'],
              onClose: () => popBack(context),
              onReview: (String key) => context.push<String>(Routes.check(key, fromBrowser: true)),
              onOpenRecipe: (String id) => context.push(Routes.detail(id)),
              onWriteOwn: () => context.push(Routes.writeOwn),
              onSnap: () => context.push(Routes.snap('cookbook')),
            ),
          ),
        ),
        GoRoute(
          path: Routes.writeOwn,
          builder: (BuildContext context, GoRouterState state) => Chrome(
            screen: FeedbackScreens.writeOwn,
            child: WriteOwnScreen(
              // Fable-pass fix: text shared in with no link arrives here pre-filled (Routes.writeOwnText).
              initialText: state.uri.queryParameters['text'],
              onClose: () => popBack(context),
              onNext: (String key) => context.pushReplacement(Routes.check(key)),
            ),
          ),
        ),
        GoRoute(
          path: '/check/:draftKey',
          builder: (BuildContext context, GoRouterState state) {
            final bool editing = state.uri.queryParameters['editing'] == 'true';
            final bool fromBrowser = state.uri.queryParameters['from'] == 'browser';
            return Chrome(
              screen: editing ? FeedbackScreens.editRecipe : FeedbackScreens.checkRecipe,
              child: CheckScreen(
                draftKey: state.pathParameters['draftKey']!,
                onClose: () => popBack(context),
                // Todd's change (1.0.17): from the browser, Save goes back to it with the id ("Saved").
                onSaved: (String id) => editing
                    ? popBack(context)
                    : fromBrowser
                        ? context.pop(id)
                        : context.pushReplacement(Routes.detail(id)),
                onOpenExisting: (String id) => context.pushReplacement(Routes.detail(id)),
              ),
            );
          },
        ),
        GoRoute(
          path: '/recipe/:id',
          builder: (BuildContext context, GoRouterState state) {
            final String id = state.pathParameters['id']!;
            return Chrome(
              screen: FeedbackScreens.recipe,
              child: DetailScreen(
                key: ValueKey<String>('detail-$id'),
                recipeId: id,
                onBack: () => popBack(context),
                onStartCooking: (int servings, bool simplified) =>
                    context.push(Routes.cooking(id, servings: servings, simplified: simplified)),
                onOpenPlus: () => context.push(Routes.plus), // M2-plus: quota line at the limit
                onOpenRecipe: (String other) => context.push(Routes.detail(other)),
                onOpenGroupRecipe: (String g, String r) => context.push(Routes.groupRecipe(g, r)),
                onEdit: (Recipe recipe) {
                  final String key =
                      DraftStore.put(PendingRecipe(recipe, DraftOrigin.written, editingId: recipe.id));
                  context.push(Routes.check(key, editing: true));
                },
                // Todd's change (1.0.21): "Adapt to my preferences".
                onAdapt: () => context.push(Routes.adapt(id)),
              ),
            );
          },
        ),
        // Todd's change (1.0.21): "Adapt to my preferences"; Save opens the new copy in place of this screen.
        GoRoute(
          path: '/recipe/:id/adapt',
          builder: (BuildContext context, GoRouterState state) {
            final String id = state.pathParameters['id']!;
            return Chrome(
              screen: FeedbackScreens.adapt,
              child: AdaptScreen(
                key: ValueKey<String>('adapt-$id'),
                recipeId: id,
                onBack: () => popBack(context),
                onSaved: (String newId) => context.pushReplacement(Routes.detail(newId)),
                onOpenPlus: () => context.push(Routes.plus),
              ),
            );
          },
        ),
        GoRoute(
          path: '/cook/:id',
          builder: (BuildContext context, GoRouterState state) {
            final String id = state.pathParameters['id']!;
            final int servings = int.tryParse(state.uri.queryParameters['servings'] ?? '') ?? 0;
            final bool simplified = state.uri.queryParameters['view'] == 'simplified';
            return Chrome(
              screen: FeedbackScreens.cookMode,
              child: CookingScreen(
                key: ValueKey<String>('cooking-$id-$servings-$simplified'),
                recipeId: id,
                servings: servings,
                simplified: simplified,
                onClose: () => popBack(context),
              ),
            );
          },
        ),
        GoRoute(
          path: '/snap',
          builder: (BuildContext context, GoRouterState state) => Chrome(
            screen: FeedbackScreens.snap,
            child: SnapScreen(
              mode: SnapMode.fromWire(state.uri.queryParameters['mode']),
              onBack: () => popBack(context),
              onDraft: (String key) => context.pushReplacement(Routes.check(key)),
            ),
          ),
        ),
        GoRoute(
          path: '/scan-pantry',
          builder: (BuildContext context, GoRouterState state) => Chrome(
            screen: FeedbackScreens.pantry,
            child: BarcodeScanScreen(target: ScanTarget.pantry, onBack: () => popBack(context)),
          ),
        ),
        GoRoute(
          path: '/scan-grocery',
          builder: (BuildContext context, GoRouterState state) => Chrome(
            screen: FeedbackScreens.settings,
            child: BarcodeScanScreen(onBack: () => popBack(context)),
          ),
        ),
        GoRoute(
          path: '/family',
          builder: (BuildContext context, GoRouterState state) => Chrome(
            screen: FeedbackScreens.settings,
            child: FamilyScreen(onBack: () => popBack(context), code: state.uri.queryParameters['code']),
          ),
        ),
        GoRoute(
          path: '/family-recipe/:id',
          builder: (BuildContext context, GoRouterState state) => Chrome(
            screen: FeedbackScreens.settings,
            child: FamilyRecipeScreen(
              recipeId: state.pathParameters['id']!,
              onBack: () => popBack(context),
              onOpenOwn: (String id) => context.pushReplacement(Routes.detail(id)),
            ),
          ),
        ),
        GoRoute(
          path: Routes.ideas,
          builder: (BuildContext context, GoRouterState state) =>
              Chrome(screen: FeedbackScreens.ideas, child: IdeasScreen(onBack: () => popBack(context))),
        ),
        GoRoute(
          path: Routes.canMake,
          builder: (BuildContext context, GoRouterState state) => Chrome(
            screen: FeedbackScreens.canMake,
            child: CanMakeScreen(
              onBack: () => popBack(context),
              onOpenRecipe: (String id) => context.push(Routes.detail(id)),
            ),
          ),
        ),
        GoRoute(
          path: Routes.starter,
          builder: (BuildContext context, GoRouterState state) => Chrome(
            screen: FeedbackScreens.pantryStarter,
            child: StarterScreen(onDone: () => popBack(context)),
          ),
        ),
        GoRoute(
          path: Routes.firstRun,
          builder: (BuildContext context, GoRouterState state) => Chrome(
            screen: FeedbackScreens.welcome,
            // firstRunDone is saved before onDone runs; the recipe box replaces the whole first-run stack.
            child: WelcomeScreen(onDone: () => context.go(Routes.library)),
          ),
        ),
        GoRoute(
          path: Routes.account,
          builder: (BuildContext context, GoRouterState state) => Chrome(
            screen: FeedbackScreens.settings,
            child: AccountScreen(
              onBack: () => popBack(context),
              onOpenPlus: () => context.push(Routes.plus),
              onImportFile: () => pushSingleTop(context, Routes.importFile()),
              onOpenTidyUp: () => context.push(Routes.tidyUp),
              onOpenIdeas: () => context.push(Routes.ideas),
              // M2-cooking/account: after deletion the app is a fresh install; clear the stack, show Welcome.
              onAccountDeleted: () => context.go(Routes.firstRun),
            ),
          ),
        ),
        GoRoute(
          path: Routes.plus,
          builder: (BuildContext context, GoRouterState state) => Chrome(
            screen: FeedbackScreens.plus,
            child: PlusScreen(onBack: () => popBack(context), onOpenDemo: () => context.push(Routes.advancedDemo)),
          ),
        ),
        GoRoute(
          path: Routes.advancedDemo,
          builder: (BuildContext context, GoRouterState state) =>
              Chrome(screen: FeedbackScreens.advancedDemo, child: AdvancedDemoScreen(onBack: () => popBack(context))),
        ),
        GoRoute(
          path: Routes.mealTrains,
          builder: (BuildContext context, GoRouterState state) => Chrome(
            screen: FeedbackScreens.mealTrains,
            child: MealTrainListScreen(
              onBack: () => popBack(context),
              onOpenTrain: (String id) => context.push(Routes.mealTrainDetail(id)),
              onCreate: (String? groupId) => context.push(Routes.mealTrainCreate(groupId)),
            ),
          ),
        ),
        GoRoute(
          path: '/meal-trains/:trainId',
          builder: (BuildContext context, GoRouterState state) {
            final String id = state.pathParameters['trainId']!;
            return Chrome(
              screen: FeedbackScreens.mealTrain,
              child: MealTrainDetailScreen(
                key: ValueKey<String>('meal-train-$id'),
                trainId: id,
                onBack: () => popBack(context),
                onOpenSummary: (String t) => context.push(Routes.mealTrainSummary(t)),
              ),
            );
          },
        ),
        GoRoute(
          path: '/meal-train-new',
          builder: (BuildContext context, GoRouterState state) => Chrome(
            screen: FeedbackScreens.newMealTrain,
            child: MealTrainCreateScreen(
              groupId: state.uri.queryParameters['groupId'],
              onBack: () => popBack(context),
              onCreated: (String id) => context.pushReplacement(Routes.mealTrainDetail(id)),
            ),
          ),
        ),
        GoRoute(
          path: '/meal-trains/:trainId/summary',
          builder: (BuildContext context, GoRouterState state) {
            final String id = state.pathParameters['trainId']!;
            return Chrome(
              screen: FeedbackScreens.mealTrainSummary,
              child: MealTrainSummaryScreen(
                key: ValueKey<String>('meal-train-summary-$id'),
                trainId: id,
                onBack: () => popBack(context),
              ),
            );
          },
        ),
        GoRoute(
          path: '/import-recipe-keeper',
          builder: (BuildContext context, GoRouterState state) {
            final String? uri = state.uri.queryParameters['uri'];
            return Chrome(
              screen: FeedbackScreens.recipeKeeper,
              child: ImportRecipeKeeperScreen(
                key: ValueKey<String>('recipekeeper-${uri ?? ''}'),
                zipUri: uri,
                onClose: () => popBack(context),
                // Recipes are saved already; land on the Recipes tab so the imports are in view (Kotlin toRecipes():
                // pop back to Library, dropping Import and Settings).
                onDone: (int count) => count > 0 ? toRecipes(context) : popBack(context),
                onTryFileImport: (String u) => context.pushReplacement(Routes.importFile(u)),
              ),
            );
          },
        ),
        GoRoute(
          path: '/import-file',
          builder: (BuildContext context, GoRouterState state) {
            final String? uri = state.uri.queryParameters['uri'];
            return Chrome(
              screen: FeedbackScreens.importFile,
              child: ImportFileScreen(
                key: ValueKey<String>('import-file-${uri ?? ''}'),
                uri: uri,
                onClose: () => popBack(context),
                onDone: (int count) => count > 0 ? toRecipes(context) : popBack(context),
                onOpenTidy: () => context.pushReplacement(Routes.tidyUpTool('CLEAN_UP')),
              ),
            );
          },
        ),
        GoRoute(
          path: Routes.tidyUp,
          builder: (BuildContext context, GoRouterState state) => Chrome(
            screen: FeedbackScreens.tidyUp,
            child: TidyUpScreen(
              onBack: () => popBack(context),
              onOpen: (TidyTool tool) => context.push(Routes.tidyUpTool(tool.wire)),
              // Todd's change (1.0.5): through the general import, which puts a Recipe Keeper zip's photos back.
              onRestorePhotos: (String uri) => context.push(Routes.importFile(uri)),
            ),
          ),
        ),
        GoRoute(
          path: '/tidy-up/:tool',
          builder: (BuildContext context, GoRouterState state) {
            void back() => popBack(context);
            void openAccount() => context.push(Routes.account);
            return switch (tidyToolOf(state.pathParameters['tool']) ?? TidyTool.pantry) {
              TidyTool.organize => Chrome(
                  screen: FeedbackScreens.tidyOrganize,
                  child: OrganizeScreen(onBack: back, onSignIn: openAccount),
                ),
              TidyTool.cleanUp => Chrome(
                  screen: FeedbackScreens.tidyClean,
                  child: CleanUpScreen(onBack: back, onSignIn: openAccount),
                ),
              TidyTool.duplicates =>
                Chrome(screen: FeedbackScreens.tidyDuplicates, child: DuplicatesScreen(onBack: back)),
              TidyTool.pantry => Chrome(screen: FeedbackScreens.tidyPantry, child: PantryTidyScreen(onBack: back)),
              TidyTool.everything => Chrome(
                  screen: FeedbackScreens.tidyEverything,
                  child: TidyEverythingScreen(onBack: back, onSignIn: openAccount),
                ),
            };
          },
        ),
        GoRoute(
          path: Routes.shopMode,
          builder: (BuildContext context, GoRouterState state) => Chrome(
            screen: FeedbackScreens.shopMode,
            // Todd's change (1.0.13): the list of stores, not one item at a time. Opened straight (nothing under it),
            // a pick goes to the List tab.
            child: ShopStoresScreen(
              onBack: () => popBack(context),
              onOpen: (String store) => context.canPop() ? context.pop(store) : context.go(Routes.grocery),
            ),
          ),
        ),
      ],
    );

StatefulShellBranch _tabRoute(String path, GoRouterWidgetBuilder builder) => StatefulShellBranch(
      routes: <RouteBase>[GoRoute(path: path, builder: builder)],
    );

/// Kotlin `navController.popBackStack()`: back one screen; nothing happens when this is the only one.
void popBack(BuildContext context) {
  // Todd's change (1.0.25): a screen at the bottom of the stack (Todd's stopped Organize run on 1.0.11) used to
  // ignore the back arrow and the swipe; it now goes home instead of doing nothing.
  if (context.canPop()) {
    context.pop();
  } else {
    context.go(Routes.library);
  }
}

/// Kotlin `NavHostController.toRecipes()`: back to the recipe box, with everything above it gone.
void toRecipes(BuildContext context) => context.go(Routes.library);

/// Kotlin `navigate(route) { launchSingleTop = true }`: no second copy when that screen is already on top.
void pushSingleTop(BuildContext context, String location) {
  final String top = GoRouter.of(context).routerDelegate.currentConfiguration.uri.path;
  if (top == Uri.parse(location).path) return;
  context.push(location);
}
