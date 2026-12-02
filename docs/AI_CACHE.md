# AI caches: the same work is paid for once

Todd, 2026-12-02 ("build caches", from the AI economics review, "Cache and precompute"). The server keeps answers it
already paid for, so the same request does not reach Anthropic twice. Code: `firebase/functions/lib/answerCache.js`,
settings: `CACHE` in `firebase/functions/config.js`.

## What is cached

| Feature | Cached? | Why |
|---|---|---|
| Simplify, Clean up (single), Standardize, Compare | Yes: `aiAnswerCache` | The answer depends only on what is sent, the model and the prompt |
| Clean up batch, Organize, File for me | No | A batch of one person's own recipes and collections never repeats |
| Adapt | No | It depends on the person's preferences (diets, allergies) and has its own consent and Save flow |
| Snap | No | The person's own photos |
| Learn an import layout | No | It is free, and learned layouts already have their own shared store (`importFormats`) |
| Label read (barcode scanner) | Yes: `products`, by barcode | The photo is never kept: only brand, product and category, for that barcode |
| Cook mode natural voice | Already cached | Its own cache in `lib/speak.js` |

**Answer cache** (`aiAnswerCache/{id}`): the id is a hash of the kind, the model, the prompt version (prompt, schema,
effort and max tokens) and the exact payload. A new prompt, schema or model therefore never reuses an old answer.

- **Only answers seen twice are kept.** The first time a request is seen, only a marker with no recipe text is written. The
  answer is stored the second time the same request is seen, so a recipe that one person sends once is never kept.
- **Re-checked every time.** Each cached answer goes through the same server checks as a fresh one before it is
  sent. A check added since the answer was stored still applies, and an answer it refuses is asked again and replaced.
- **Nothing about the person is stored:** no uid, no request id, no email.

**Barcode cache** (`products/{GTIN-14}`): the app sends the scanned barcode along with the label photo. The model
never sees the barcode.

- **Served after 2 agreeing reads.** A product is served from the cache only once 2 reads of that barcode agree on its
  name (`CACHE.products.confirmReads`), so one blurry photo or a prank never names a product for everyone.
- **Store-only codes are never cached.** In-store, variable-weight and coupon codes mean different things in different
  shops.
- **Older app versions** send no barcode and work as before.

Neither collection matches a Firestore rule, so no app or website can read or write them.

## What a cached answer costs the person

The same as a fresh one (`CACHE.chargeOnHit: true`, Todd: the saving is ours). A label read from the barcode cache
still counts as a read: 1 action per 50, and it counts towards the daily cap. Set `chargeOnHit: false` to make cached
answers free (a deploy).

## Costs

| | Firestore | US$ |
|---|---|---|
| A request that is not in the cache | 1 read + 1 small write | about $0.0000024 |
| A request answered from the cache | 1 read + 1 update (hit count) + 1 counter write | about $0.000004 |
| What a hit saves | the model call | Simplify about $0.0115, Standardize $0.0085, Compare $0.0139, Clean up $0.0006, label read $0.0003 |
| Storage | a few KB an answer | pennies a month |
| TTL deletes | billed as ordinary deletes | about $0.0000002 each |

There is no new standing Google Cloud cost and no new service.

## One-time setup (Todd): let old entries expire

Each doc has an `expiresAt` field: 90 days for answers, 365 for products. A TTL policy deletes expired docs; until it
runs, the server already ignores them. Run this once (the gcloud CLI, signed in as an owner):

```
gcloud firestore fields ttls update expiresAt --collection-group=aiAnswerCache --enable-ttl --project=recipe-14bb2
gcloud firestore fields ttls update expiresAt --collection-group=products --enable-ttl --project=recipe-14bb2
```

Check: `gcloud firestore fields ttls list --project=recipe-14bb2`. Without these commands nothing breaks: old docs just
stay, as a few KB each.

## Watching it

- `node firebase/tools/ai-costs.js` has a **Cache** section with hits, fresh asks, hit rate and dollars saved by
  feature (`aiCosts/{month}.cache`).
- The daily `scaleWatch` logs an `ai_cache_saved` line for information only. It has no limit, so it never emails.
- Cloud Logging, `jsonPayload.event="aiCache"`: `hit`, `recheckRefused`, `readError`, `writeError`.

## Switching it off, or starting over

| What | How | Deploy? |
|---|---|---|
| All caches off | Firestore `config/ai`: `{cache: {off: true}}` | No (within a minute) |
| One kind off | `config/ai`: `{cache: {kinds: {simplify: false}}}` | No |
| Barcode cache off | `config/ai`: `{cache: {products: false}}` | No |
| Drop every cached answer | Bump `CACHE.version` in `config.js` | Yes |
| Serve a product after the first read | `CACHE.products.confirmReads: 1` | Yes |
