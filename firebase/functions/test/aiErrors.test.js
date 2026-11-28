// app 1.0.12: aiRequest says why a model call failed, without changing the code older apps read.
const test = require('node:test');
const assert = require('node:assert');
const { ModelAnswerError } = require('../lib/model');
const { modelFailure, REFUSED_MESSAGE, MODEL_MESSAGE } = require('../lib/aiErrors');

test('an answer our own check refused: reason refused, not counted, code unchanged', () => {
  const f = modelFailure(new ModelAnswerError('tidy changed a number in the title', 'end_turn'));
  assert.deepStrictEqual(f, { code: 'unavailable', message: REFUSED_MESSAGE, details: { reason: 'refused', counted: false } });
});

test('the model not answering (timeout, overload, API error): reason model, not counted', () => {
  for (const e of [Object.assign(new Error('timeout'), { name: 'APIConnectionTimeoutError' }),
    Object.assign(new Error('overloaded'), { status: 529 }), undefined]) {
    const f = modelFailure(e);
    assert.strictEqual(f.code, 'unavailable');
    assert.strictEqual(f.message, MODEL_MESSAGE);
    assert.deepStrictEqual(f.details, { reason: 'model', counted: false });
  }
});
