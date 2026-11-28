// Todd's change (app 1.0.33): the person a meal train is for (recipientUid, a group member the organizer picks) adds
// the when and where: they read and write the private delivery details and write ONLY a day's deliveryNote.
// Needs the Firestore emulator (skips without it).
'use strict';

const { describe, it, before, after, beforeEach } = require('node:test');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const { doc, getDoc, setDoc, updateDoc, setLogLevel } = require('firebase/firestore');

setLogLevel('silent');
const { PROJECT_ID, RULES, firestoreEmulator } = require('./helpers');

const skip = firestoreEmulator() ? false : 'Firestore emulator not running (use firebase emulators:exec)';

describe('meal train recipient: delivery details and day notes', { skip }, () => {
  let env;
  before(async () => {
    const [host, port] = firestoreEmulator().split(':');
    env = await initializeTestEnvironment({ projectId: PROJECT_ID, firestore: { rules: RULES, host, port: Number(port) } });
  });
  after(async () => { if (env) await env.cleanup(); });
  beforeEach(async () => { await env.clearFirestore(); });

  const db = (uid) => env.authenticatedContext(uid).firestore();
  const T = 'groups/g1/mealTrains/t1';
  const member = (name, role = 'member') => ({ name, role });

  async function seed({ recipientUid = 'rae' } = {}) {
    await env.withSecurityRulesDisabled(async (ctx) => {
      const f = ctx.firestore();
      await setDoc(doc(f, 'groups/g1'), {
        name: 'Friends', ownerUid: 'org', memberUids: ['org', 'rae', 'vic', 'bob'],
        members: { org: member('Org', 'owner'), rae: member('Rae'), vic: member('Vic'), bob: member('Bob') },
      });
      await setDoc(doc(f, T), { organizerUid: 'org', recipientName: 'Rae', startEpochDay: 100, endEpochDay: 110,
        ...(recipientUid ? { recipientUid } : {}) });
      await setDoc(doc(f, `${T}/private/details`), { address: '1 Elm St', dropoffWindow: '5-6pm' });
      await setDoc(doc(f, `${T}/slots/s1`), { epochDay: 101, volunteerUid: 'vic', dishTitle: 'Soup' });
      await setDoc(doc(f, `${T}/claims/vic`), { slotId: 's1' });
    });
  }

  it('the recipient reads and edits the delivery details; another member does not', async () => {
    await seed();
    await assertSucceeds(getDoc(doc(db('rae'), `${T}/private/details`)));
    await assertSucceeds(updateDoc(doc(db('rae'), `${T}/private/details`), { dropoffNotes: 'Side door, ring twice' }));
    await assertFails(getDoc(doc(db('bob'), `${T}/private/details`)));
    await assertFails(updateDoc(doc(db('bob'), `${T}/private/details`), { dropoffNotes: 'x' }));
    // the volunteer who picked a day still reads them
    await assertSucceeds(getDoc(doc(db('vic'), `${T}/private/details`)));
  });

  it('the recipient writes only a day\'s deliveryNote; the volunteer cannot write it', async () => {
    await seed();
    await assertSucceeds(updateDoc(doc(db('rae'), `${T}/slots/s1`), { deliveryNote: 'Porch cooler is fine' }));
    await assertFails(updateDoc(doc(db('rae'), `${T}/slots/s1`), { dishTitle: 'Pizza' }));
    await assertFails(updateDoc(doc(db('vic'), `${T}/slots/s1`), { deliveryNote: 'mine' }));
  });

  it('without a recipientUid nobody but the organizer edits the details; the organizer picks the recipient', async () => {
    await seed({ recipientUid: null });
    await assertFails(updateDoc(doc(db('rae'), `${T}/private/details`), { dropoffNotes: 'x' }));
    await assertSucceeds(updateDoc(doc(db('org'), T), { recipientUid: 'rae' }));
    await assertFails(updateDoc(doc(db('bob'), T), { recipientUid: 'bob' }));
    await assertSucceeds(updateDoc(doc(db('rae'), `${T}/private/details`), { dropoffNotes: 'Back gate' }));
  });
});
