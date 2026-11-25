// Phase 3 (data): writes DataStore Preferences files with the REAL androidx.datastore 1.3.0 serializer (the library
// that wrote settings.preferences_pb / entitlement.preferences_pb on Kotlin phones), and reads any .preferences_pb
// files back, printing one line per key. Run with the JDK 21 source launcher (no javac step), classpath =
// datastore-preferences-core-android 1.3.0 classes.jar (from the AAR), datastore-core-android 1.3.0 classes.jar,
// datastore-preferences-proto 1.3.0, datastore-preferences-external-protobuf 1.3.0, kotlin-stdlib 2.4.21,
// kotlinx-coroutines-core-jvm, okio-jvm (all from C:\Users\todd\.gradle\caches\modules-2\files-2.1):
//
//   java -Xmx512m -cp <jars> DataStoreFixtures.java write <out-dir>
//   java -Xmx512m -cp <jars> DataStoreFixtures.java read <file> [<file> ...]
//
// The output of `write` is committed as test\data\fixtures\datastore\*.preferences_pb; the `read` output for the
// Dart-encoded files is pinned in test\data\settings_store_test.dart.
import androidx.datastore.preferences.core.MutablePreferences;
import androidx.datastore.preferences.core.Preferences;
import androidx.datastore.preferences.core.PreferencesFactory;
import androidx.datastore.preferences.core.PreferencesFileSerializer;
import androidx.datastore.preferences.core.PreferencesKeys;
import kotlin.coroutines.Continuation;
import kotlin.coroutines.CoroutineContext;
import kotlin.coroutines.EmptyCoroutineContext;
import kotlin.coroutines.intrinsics.IntrinsicsKt;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;

public class DataStoreFixtures {
    interface Call<T> { Object apply(Continuation<? super T> c) throws Exception; }

    @SuppressWarnings("unchecked")
    static <T> T blocking(Call<T> call) throws Exception {
        Continuation<T> c = new Continuation<T>() {
            @Override public CoroutineContext getContext() { return EmptyCoroutineContext.INSTANCE; }
            @Override public void resumeWith(Object result) { throw new IllegalStateException("suspended"); }
        };
        Object r = call.apply(c);
        if (r == IntrinsicsKt.getCOROUTINE_SUSPENDED()) throw new IllegalStateException("suspended");
        return (T) r;
    }

    static void write(Preferences p, File f) throws Exception {
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        blocking(c -> PreferencesFileSerializer.INSTANCE.writeTo(p, bytes, c));
        try (FileOutputStream out = new FileOutputStream(f)) { out.write(bytes.toByteArray()); }
        System.out.println("wrote " + f.getName() + " " + bytes.size() + " bytes");
    }

    static MutablePreferences prefs() { return PreferencesFactory.createMutable(new Preferences.Pair[0]); }

    @SuppressWarnings("unchecked")
    public static void main(String[] args) throws Exception {
        if (args[0].equals("write")) {
            File dir = new File(args[1]);
            dir.mkdirs();

            // A Kotlin phone that went through first run on 0.2.13 (Settings.kt keys; first_run_done never written
            // because it seeded on milestone 1, so the fallback seeded || starter_done applies).
            MutablePreferences s = prefs();
            s.set(PreferencesKeys.stringKey("units"), "METRIC");
            s.set(PreferencesKeys.booleanKey("starter_done"), true);
            s.set(PreferencesKeys.booleanKey("seeded"), true);
            s.set(PreferencesKeys.stringKey("store_preference"), "MEIJER");
            s.set(PreferencesKeys.longKey("last_sync_at"), 1764000000123L);
            s.set(PreferencesKeys.stringKey("sync_owner_uid"), "uid-Abc_123");
            s.set(PreferencesKeys.booleanKey("photo_backup_on"), false);
            s.set(PreferencesKeys.booleanKey("photo_backup_any_network"), true);
            s.set(PreferencesKeys.booleanKey("photo_backup_told"), true);
            write(s, new File(dir, "settings.preferences_pb"));

            // Explicit first_run_done = false wins over the fallback; unknown enum strings fall back to defaults.
            MutablePreferences s2 = prefs();
            s2.set(PreferencesKeys.booleanKey("seeded"), true);
            s2.set(PreferencesKeys.booleanKey("first_run_done"), false);
            s2.set(PreferencesKeys.stringKey("units"), "IMPERIAL");
            s2.set(PreferencesKeys.stringKey("store_preference"), "kroger");
            write(s2, new File(dir, "settings_explicit.preferences_pb"));

            // Every Value kind the PreferenceMap proto has, with edge values.
            MutablePreferences all = prefs();
            all.set(PreferencesKeys.booleanKey("bool_false"), false);
            all.set(PreferencesKeys.booleanKey("bool_true"), true);
            all.set(PreferencesKeys.floatKey("float"), -1.5f);
            all.set(PreferencesKeys.intKey("int_neg"), -42);
            all.set(PreferencesKeys.intKey("int_zero"), 0);
            all.set(PreferencesKeys.intKey("int_max"), Integer.MAX_VALUE);
            all.set(PreferencesKeys.longKey("long_min"), Long.MIN_VALUE);
            all.set(PreferencesKeys.longKey("long_big"), 1L << 40);
            all.set(PreferencesKeys.doubleKey("double"), 0.1);
            all.set(PreferencesKeys.stringKey("string_empty"), "");
            all.set(PreferencesKeys.stringKey("string_unicode"), "Caf\u00e9 \ud83c\udf45 \u00bd");
            all.set(PreferencesKeys.stringSetKey("set"), new LinkedHashSet<>(Arrays.asList("b", "a", "\u00e9")));
            all.set(PreferencesKeys.stringSetKey("set_empty"), new LinkedHashSet<String>());
            all.set(PreferencesKeys.byteArrayKey("bytes"), new byte[] {0, 1, (byte) 0xFF, 0x7F});
            write(all, new File(dir, "all_types.preferences_pb"));

            // PlusEntitlementService's cache (holds no tokens).
            MutablePreferences e = prefs();
            e.set(PreferencesKeys.stringKey("uid"), "uid-Abc_123");
            e.set(PreferencesKeys.stringKey("source"), "PLAY");
            e.set(PreferencesKeys.booleanKey("family"), true);
            write(e, new File(dir, "entitlement.preferences_pb"));

            write(prefs(), new File(dir, "empty.preferences_pb"));
            return;
        }
        for (int i = 1; i < args.length; i++) {
            File f = new File(args[i]);
            Preferences p;
            try (FileInputStream in = new FileInputStream(f)) {
                p = blocking(c -> PreferencesFileSerializer.INSTANCE.readFrom(in, c));
            } catch (Exception ex) {
                System.out.println("FILE " + f.getName() + " ERROR " + ex.getClass().getSimpleName());
                continue;
            }
            System.out.println("FILE " + f.getName());
            List<String> lines = new ArrayList<>();
            for (Map.Entry<Preferences.Key<?>, Object> en : p.asMap().entrySet()) {
                Object v = en.getValue();
                String shown;
                if (v instanceof byte[]) shown = "bytes" + Arrays.toString((byte[]) v);
                else if (v instanceof java.util.Set) {
                    List<String> sorted = new ArrayList<>((java.util.Set<String>) v);
                    Collections.sort(sorted);
                    shown = "set" + sorted;
                } else shown = v.getClass().getSimpleName() + ":" + v;
                lines.add(en.getKey().getName() + " = " + shown);
            }
            Collections.sort(lines);
            for (String l : lines) System.out.println("  " + l);
        }
    }
}
