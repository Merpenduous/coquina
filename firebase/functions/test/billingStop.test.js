// The hard spending stop (Todd, $100/month): decide on budget messages; detach billing once, idempotently.
'use strict';

const { describe, it } = require('node:test');
const assert = require('node:assert/strict');
const b = require('../lib/billingStop');

const msg = (o) => Buffer.from(JSON.stringify(o)).toString('base64');

describe('billing stop', () => {
  it('under budget does nothing; at or over budget stops', () => {
    const base = { budgetDisplayName: 'recipe-14bb2 hard stop', alertThresholdExceeded: 0.5, budgetAmount: 100,
      budgetAmountType: 'SPECIFIED_AMOUNT', currencyCode: 'USD', costIntervalStart: '2026-11-01T08:00:00Z' };
    assert.equal(b.decide({ ...base, costAmount: 0 }).stop, false);
    assert.equal(b.decide({ ...base, costAmount: 49.99 }).stop, false);
    assert.equal(b.decide({ ...base, costAmount: 99.99 }).stop, false);
    assert.equal(b.decide({ ...base, costAmount: 100 }).stop, true);
    assert.equal(b.decide({ ...base, costAmount: 250.5 }).stop, true);
  });

  it('anything unreadable or odd never stops billing', () => {
    assert.equal(b.decide(null).stop, false);
    assert.equal(b.decide({}).stop, false);
    assert.equal(b.decide({ costAmount: 'x', budgetAmount: 100 }).stop, false);
    assert.equal(b.decide({ costAmount: 500, budgetAmount: 0 }).stop, false);
    assert.equal(b.decide({ costAmount: 500, budgetAmount: 100, currencyCode: 'EUR' }).stop, false);
    assert.equal(b.parseMessage('not base64 json'), null);
    assert.deepEqual(b.parseMessage(msg({ costAmount: 1, budgetAmount: 100 })), { costAmount: 1, budgetAmount: 100 });
  });

  it('detaches once: an already detached project is left alone', async () => {
    const calls = [];
    let enabled = true;
    const request = async ({ url, method, data }) => {
      calls.push({ url, method, data });
      if (method === 'GET') return { data: { billingEnabled: enabled } };
      enabled = false;
      return { data: {} };
    };
    assert.equal(await b.detachBilling(request), 'detached');
    assert.deepEqual(calls[1], { url: 'https://cloudbilling.googleapis.com/v1/projects/recipe-14bb2/billingInfo',
      method: 'PUT', data: { billingAccountName: '' } });
    assert.equal(await b.detachBilling(request), 'already-off');
    assert.equal(calls.filter((c) => c.method === 'PUT').length, 1);
  });

  it('index.js: stopBilling listens on billing-kill and only acts on a stop decision', () => {
    const src = require('node:fs').readFileSync(require('node:path').join(__dirname, '..', 'index.js'), 'utf8');
    assert.match(src, /onMessagePublished\(\{ topic: 'billing-kill'/);
    assert.match(src, /if \(!d\.stop\)/);
    assert.match(src, /billingStop\.detachBilling\(/);
  });
});
