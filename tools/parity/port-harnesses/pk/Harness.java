// Runs the real Kotlin parse/grocery code (compiled read-only into ../harness/out) over corpus.json and writes the
// expected values for the Dart parity tests. ASCII-only source: special characters come from the corpus file.
import digital.bluegrass.coquina.domain.DetectedTimer;
import digital.bluegrass.coquina.domain.RecipeDraft;
import digital.bluegrass.coquina.domain.grocery.AisleCategorizer;
import digital.bluegrass.coquina.domain.grocery.GroceryMerger;
import digital.bluegrass.coquina.domain.grocery.MeijerSearch;
import digital.bluegrass.coquina.domain.model.*;
import digital.bluegrass.coquina.domain.parse.IngredientParser;
import digital.bluegrass.coquina.domain.parse.PasteSplitter;
import digital.bluegrass.coquina.domain.parse.StepLinker;
import digital.bluegrass.coquina.domain.parse.TimerDetector;
import kotlinx.serialization.json.*;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;

public class Harness {
    static final char BS = (char) 92;

    static String q(String s) {
        if (s == null) return "null";
        StringBuilder b = new StringBuilder("\"");
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (c == '"') b.append(BS).append('"');
            else if (c == BS) b.append(BS).append(BS);
            else if (c < 0x20 || c >= 0x7F) b.append(BS).append('u').append(String.format("%04X", (int) c));
            else b.append(c);
        }
        return b.append('"').toString();
    }

    static String d(Double v) {
        if (v == null) return "null";
        if (v.isNaN() || v.isInfinite()) return q(v.toString());
        return v.toString();
    }

    static String i(Integer v) { return v == null ? "null" : v.toString(); }

    static String strs(List<String> xs) {
        StringBuilder b = new StringBuilder("[");
        for (int k = 0; k < xs.size(); k++) { if (k > 0) b.append(','); b.append(q(xs.get(k))); }
        return b.append(']').toString();
    }

    static String ints(List<Integer> xs) {
        StringBuilder b = new StringBuilder("[");
        for (int k = 0; k < xs.size(); k++) { if (k > 0) b.append(','); b.append(xs.get(k)); }
        return b.append(']').toString();
    }

    static String err(Throwable t) { return "{\"error\":" + q(t.getClass().getSimpleName()) + "}"; }

    static String ing(Ingredient x) {
        Amount a = x.getAmount();
        String amount = a == null ? "null" : "[" + d(a.getMin()) + "," + d(a.getMax()) + "]";
        return "{\"raw\":" + q(x.getRaw()) + ",\"amount\":" + amount + ",\"unit\":" + q(x.getUnit() == null ? null : x.getUnit().name())
            + ",\"unitText\":" + q(x.getUnitText()) + ",\"name\":" + q(x.getName()) + ",\"note\":" + q(x.getNote())
            + ",\"section\":" + q(x.getSection()) + "}";
    }

    static String str(JsonElement e) {
        if (e == null || e instanceof JsonNull) return null;
        return ((JsonPrimitive) e).getContent();
    }

    static List<String> strList(JsonElement e) {
        List<String> out = new ArrayList<>();
        for (JsonElement x : (JsonArray) e) out.add(str(x));
        return out;
    }

    static GroceryItem item(JsonObject o) {
        String name = str(o.get("name"));
        String key = o.containsKey("key") ? str(o.get("key")) : GroceryMerger.INSTANCE.keyOf(name);
        Amount amount = null;
        JsonElement a = o.get("amount");
        if (a != null && !(a instanceof JsonNull)) {
            JsonObject ao = (JsonObject) a;
            double min = Double.parseDouble(str(ao.get("min")));
            Double max = ao.containsKey("max") && !(ao.get("max") instanceof JsonNull) ? Double.parseDouble(str(ao.get("max"))) : null;
            amount = new Amount(min, max);
        }
        String unit = str(o.get("unit"));
        return new GroceryItem(str(o.get("id")), key, name, amount, unit == null ? null : MeasureUnit.valueOf(unit),
            str(o.get("unitText")), AisleCategory.valueOf(str(o.get("category"))), strList(o.get("fromRecipes")),
            Boolean.parseBoolean(str(o.get("checked"))), Boolean.parseBoolean(str(o.get("manual"))),
            str(o.get("pantryNote")), strList(o.get("sources")));
    }

    static String itemJson(GroceryItem x) {
        Amount a = x.getAmount();
        String amount = a == null ? "null" : "{\"min\":" + d(a.getMin()) + (a.getMax() == null ? "" : ",\"max\":" + d(a.getMax())) + "}";
        return "{\"id\":" + q(x.getId()) + ",\"key\":" + q(x.getKey()) + ",\"name\":" + q(x.getName()) + ",\"amount\":" + amount
            + ",\"unit\":" + q(x.getUnit() == null ? null : x.getUnit().name()) + ",\"unitText\":" + q(x.getUnitText())
            + ",\"category\":" + q(x.getCategory().name()) + ",\"fromRecipes\":" + strs(x.getFromRecipes())
            + ",\"checked\":" + x.getChecked() + ",\"manual\":" + x.getManual() + ",\"pantryNote\":" + q(x.getPantryNote())
            + ",\"sources\":" + strs(x.getSources()) + "}";
    }

    static String itemsJson(List<GroceryItem> xs) {
        StringBuilder b = new StringBuilder("[");
        for (int k = 0; k < xs.size(); k++) { if (k > 0) b.append(','); b.append(itemJson(xs.get(k))); }
        return b.append(']').toString();
    }

    static String toStrings(List<GroceryItem> xs) {
        List<String> out = new ArrayList<>();
        for (GroceryItem x : xs) out.add(x.toString());
        return strs(out);
    }

    static String noId(GroceryItem x) {
        return x.toString().replaceFirst("^GroceryItem[(]id=[^,]*,", "GroceryItem(id=,");
    }

    static Recipe recipe(String title, List<Ingredient> ings) {
        return new Recipe(title, title, "", null, null, null, null, null, null, null, null, null, ings, List.of(), List.of(),
            List.of(), List.of(), false, null, "", "my-box", 0, 0L, 0L);
    }

    public static void main(String[] args) throws Exception {
        JsonObject corpus = (JsonObject) Json.Default.parseToJsonElement(Files.readString(Path.of(args[0]), StandardCharsets.UTF_8));
        StringBuilder parse = new StringBuilder("{\"strings\":[");
        StringBuilder grocery = new StringBuilder("{\"strings\":[");
        boolean first = true;
        for (JsonElement e : (JsonArray) corpus.get("strings")) {
            String s = str(e);
            if (!first) { parse.append(",\n"); grocery.append(",\n"); }
            first = false;
            parse.append("{\"s\":").append(q(s));
            try { parse.append(",\"parse\":").append(ing(IngredientParser.INSTANCE.parse(s, null))); }
            catch (Throwable t) { parse.append(",\"parse\":").append(err(t)); }
            try {
                List<String> notes = new ArrayList<>();
                String r = IngredientParser.INSTANCE.takeInnerParens$main(s, notes);
                parse.append(",\"parens\":[").append(q(r)).append(",").append(strs(notes)).append("]");
            } catch (Throwable t) { parse.append(",\"parens\":").append(err(t)); }
            try {
                StringBuilder tb = new StringBuilder("[");
                List<DetectedTimer> ts = TimerDetector.INSTANCE.find(s);
                for (int k = 0; k < ts.size(); k++) {
                    DetectedTimer t = ts.get(k);
                    if (k > 0) tb.append(',');
                    tb.append('[').append(q(t.getLabel())).append(',').append(t.getSeconds()).append(',').append(t.getStart())
                        .append(',').append(t.getEndExclusive()).append(']');
                }
                parse.append(",\"timers\":").append(tb).append(']');
            } catch (Throwable t) { parse.append(",\"timers\":").append(err(t)); }
            try { parse.append(",\"duration\":").append(i(TimerDetector.INSTANCE.parseDurationSeconds$main(s))); }
            catch (Throwable t) { parse.append(",\"duration\":").append(err(t)); }
            try { parse.append(",\"tokens\":").append(strs(StepLinker.INSTANCE.tokens$main(s))); }
            catch (Throwable t) { parse.append(",\"tokens\":").append(err(t)); }
            try { parse.append(",\"splitLines\":").append(strs(PasteSplitter.INSTANCE.splitLines(s))); }
            catch (Throwable t) { parse.append(",\"splitLines\":").append(err(t)); }
            parse.append('}');

            grocery.append("{\"s\":").append(q(s));
            try { grocery.append(",\"keyOf\":").append(q(GroceryMerger.INSTANCE.keyOf(s))); }
            catch (Throwable t) { grocery.append(",\"keyOf\":").append(err(t)); }
            try { grocery.append(",\"singular\":").append(q(GroceryMerger.INSTANCE.singular$main(s))); }
            catch (Throwable t) { grocery.append(",\"singular\":").append(err(t)); }
            try { grocery.append(",\"categorize\":").append(q(AisleCategorizer.INSTANCE.categorize(s).name())); }
            catch (Throwable t) { grocery.append(",\"categorize\":").append(err(t)); }
            try { grocery.append(",\"queryFor\":").append(q(MeijerSearch.INSTANCE.queryFor(s))); }
            catch (Throwable t) { grocery.append(",\"queryFor\":").append(err(t)); }
            try { grocery.append(",\"url\":").append(q(MeijerSearch.INSTANCE.url(s))); }
            catch (Throwable t) { grocery.append(",\"url\":").append(err(t)); }
            try {
                Ingredient raw = new Ingredient(s, null, null, null, s, null, null);
                List<GroceryItem> items = GroceryMerger.INSTANCE.fromRecipe(recipe("R", List.of(raw)), 1.0, null);
                StringBuilder fb = new StringBuilder("[");
                for (GroceryItem x : items) {
                    if (fb.length() > 1) fb.append(',');
                    fb.append('[').append(q(x.getName())).append(',').append(q(x.getKey())).append(',').append(q(x.getCategory().name())).append(']');
                }
                grocery.append(",\"fromName\":").append(fb).append(']');
            } catch (Throwable t) { grocery.append(",\"fromName\":").append(err(t)); }
            grocery.append('}');
        }
        parse.append("],\n\"pastes\":[");
        first = true;
        for (JsonElement e : (JsonArray) corpus.get("pastes")) {
            String text = str(e);
            if (!first) parse.append(",\n");
            first = false;
            parse.append("{\"text\":").append(q(text)).append(",\"draft\":");
            try {
                RecipeDraft r = PasteSplitter.INSTANCE.split(text);
                parse.append("{\"title\":").append(q(r.getTitle())).append(",\"description\":").append(q(r.getDescription()))
                    .append(",\"servings\":").append(i(r.getServings())).append(",\"yieldText\":").append(q(r.getYieldText()))
                    .append(",\"prepMinutes\":").append(i(r.getPrepMinutes())).append(",\"cookMinutes\":").append(i(r.getCookMinutes()))
                    .append(",\"totalMinutes\":").append(i(r.getTotalMinutes())).append(",\"ingredients\":").append(strs(r.getIngredients()))
                    .append(",\"steps\":").append(strs(r.getSteps())).append('}');
            } catch (Throwable t) { parse.append(err(t)); }
            parse.append('}');
        }
        parse.append("],\n\"links\":[");
        first = true;
        for (JsonElement e : (JsonArray) corpus.get("links")) {
            JsonObject o = (JsonObject) e;
            List<String> ingLines = strList(o.get("ingredients"));
            List<String> stepLines = strList(o.get("steps"));
            if (!first) parse.append(",\n");
            first = false;
            parse.append("{\"ingredients\":").append(strs(ingLines)).append(",\"steps\":").append(strs(stepLines)).append(",\"refs\":");
            try {
                List<Ingredient> ings = new ArrayList<>();
                for (String l : ingLines) ings.add(IngredientParser.INSTANCE.parse(l, null));
                List<Step> steps = new ArrayList<>();
                for (String l : stepLines) steps.add(new Step(l, null, List.of(), null, List.of()));
                StringBuilder rb = new StringBuilder("[");
                List<Step> linked = StepLinker.INSTANCE.link(ings, steps);
                for (int k = 0; k < linked.size(); k++) { if (k > 0) rb.append(','); rb.append(ints(linked.get(k).getIngredientRefs())); }
                parse.append(rb).append(']');
            } catch (Throwable t) { parse.append(err(t)); }
            parse.append('}');
        }
        parse.append("]}\n");

        grocery.append("],\n\"merges\":[");
        first = true;
        for (JsonElement e : (JsonArray) corpus.get("merges")) {
            JsonObject o = (JsonObject) e;
            List<GroceryItem> ex = new ArrayList<>(), in = new ArrayList<>();
            for (JsonElement x : (JsonArray) o.get("existing")) ex.add(item((JsonObject) x));
            for (JsonElement x : (JsonArray) o.get("incoming")) in.add(item((JsonObject) x));
            if (!first) grocery.append(",\n");
            first = false;
            grocery.append("{\"existing\":").append(itemsJson(ex)).append(",\"incoming\":").append(itemsJson(in)).append(",\"merged\":");
            try { grocery.append(toStrings(GroceryMerger.INSTANCE.merge(ex, in))); } catch (Throwable t) { grocery.append(err(t)); }
            grocery.append('}');
        }
        grocery.append("],\n\"displays\":[");
        first = true;
        for (JsonElement e : (JsonArray) corpus.get("displays")) {
            GroceryItem x = item((JsonObject) e);
            if (!first) grocery.append(",\n");
            first = false;
            grocery.append("{\"item\":").append(itemJson(x));
            try { grocery.append(",\"us\":").append(q(GroceryMerger.INSTANCE.display(x, UnitSystem.US))); } catch (Throwable t) { grocery.append(",\"us\":").append(err(t)); }
            try { grocery.append(",\"metric\":").append(q(GroceryMerger.INSTANCE.display(x, UnitSystem.METRIC))); } catch (Throwable t) { grocery.append(",\"metric\":").append(err(t)); }
            grocery.append('}');
        }
        grocery.append("],\n\"shares\":[");
        first = true;
        for (JsonElement e : (JsonArray) corpus.get("shares")) {
            List<GroceryItem> xs = new ArrayList<>();
            for (JsonElement x : (JsonArray) e) xs.add(item((JsonObject) x));
            if (!first) grocery.append(",\n");
            first = false;
            grocery.append("{\"items\":").append(itemsJson(xs));
            try { grocery.append(",\"us\":").append(q(GroceryMerger.INSTANCE.shareText(xs, UnitSystem.US))); } catch (Throwable t) { grocery.append(",\"us\":").append(err(t)); }
            try { grocery.append(",\"metric\":").append(q(GroceryMerger.INSTANCE.shareText(xs, UnitSystem.METRIC))); } catch (Throwable t) { grocery.append(",\"metric\":").append(err(t)); }
            grocery.append('}');
        }
        grocery.append("],\n\"skips\":[");
        first = true;
        for (JsonElement e : (JsonArray) corpus.get("skips")) {
            JsonObject o = (JsonObject) e;
            List<GroceryItem> xs = new ArrayList<>();
            for (JsonElement x : (JsonArray) o.get("items")) xs.add(item((JsonObject) x));
            List<PantryItem> pantry = new ArrayList<>();
            StringBuilder pj = new StringBuilder("[");
            for (JsonElement x : (JsonArray) o.get("pantry")) {
                JsonObject p = (JsonObject) x;
                PantryLevel level = PantryLevel.valueOf(str(p.get("level")));
                pantry.add(new PantryItem(str(p.get("id")), str(p.get("name")), PantryCategory.OTHER, level, null, 0, 0L, level.getTopFraction()));
                if (pj.length() > 1) pj.append(',');
                pj.append("{\"id\":").append(q(str(p.get("id")))).append(",\"name\":").append(q(str(p.get("name"))))
                    .append(",\"level\":").append(q(level.name())).append('}');
            }
            pj.append(']');
            if (!first) grocery.append(",\n");
            first = false;
            grocery.append("{\"items\":").append(itemsJson(xs)).append(",\"pantry\":").append(pj);
            try {
                kotlin.Pair<List<GroceryItem>, List<GroceryItem>> r = GroceryMerger.INSTANCE.skipPantry(xs, pantry);
                grocery.append(",\"toBuy\":").append(toStrings(r.getFirst())).append(",\"skipped\":").append(toStrings(r.getSecond()));
            } catch (Throwable t) { grocery.append(",\"toBuy\":").append(err(t)); }
            grocery.append('}');
        }
        grocery.append("],\n\"recipes\":[");
        first = true;
        for (JsonElement e : (JsonArray) corpus.get("recipes")) {
            JsonObject o = (JsonObject) e;
            String title = str(o.get("title"));
            List<String> lines = strList(o.get("lines"));
            double factor = Double.parseDouble(str(o.get("factor")));
            String source = str(o.get("source"));
            if (!first) grocery.append(",\n");
            first = false;
            grocery.append("{\"title\":").append(q(title)).append(",\"lines\":").append(strs(lines)).append(",\"factor\":").append(d(factor))
                .append(",\"source\":").append(q(source)).append(",\"items\":");
            try {
                List<Ingredient> ings = new ArrayList<>();
                for (String l : lines) ings.add(IngredientParser.INSTANCE.parse(l, null));
                List<String> out = new ArrayList<>();
                for (GroceryItem x : GroceryMerger.INSTANCE.fromRecipe(recipe(title, ings), factor, source)) out.add(noId(x));
                grocery.append(strs(out));
            } catch (Throwable t) { grocery.append(err(t)); }
            grocery.append('}');
        }
        grocery.append("]}\n");
        Files.writeString(Path.of(args[1]), parse.toString(), StandardCharsets.US_ASCII);
        Files.writeString(Path.of(args[2]), grocery.toString(), StandardCharsets.US_ASCII);
        System.out.println("ok");
    }
}
