/**
 * اختبارات قواعد Firestore — تُشغَّل عبر:
 *   npm test
 * (firebase emulators:exec --only firestore)
 */
import { readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { after, before, beforeEach, describe, it } from 'node:test';
import assert from 'node:assert/strict';
import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import { doc, getDoc, serverTimestamp, setDoc, updateDoc } from 'firebase/firestore';

const __dirname = dirname(fileURLToPath(import.meta.url));
const rules = readFileSync(resolve(__dirname, '../firestore.rules'), 'utf8');

/** @type {import('@firebase/rules-unit-testing').RulesTestEnvironment} */
let testEnv;

async function seed(data) {
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    for (const [path, value] of Object.entries(data)) {
      await setDoc(doc(db, path), value);
    }
  });
}

before(async () => {
  testEnv = await initializeTestEnvironment({
    projectId: 'demo-barrr',
    firestore: { rules, host: '127.0.0.1', port: 8080 },
  });
});

after(async () => {
  await testEnv?.cleanup();
});

beforeEach(async () => {
  await testEnv.clearFirestore();
});

describe('Firestore rules', () => {
  it('lets guests register or refresh their install token without reading it', async () => {
    const ref = doc(testEnv.unauthenticatedContext().firestore(),
      'installTokens/1234567890abcdef1234567890abcdef');
    const guest = {
      token: 'test-guest-registration-token',
      platform: 'android',
      updatedAt: serverTimestamp(),
    };
    await assertFails(setDoc(ref, { ...guest, updatedAt: { arbitrary: true } }));
    await assertFails(setDoc(ref, { ...guest, claimedAt: serverTimestamp() }));
    await assertSucceeds(setDoc(ref, guest));
    await assertSucceeds(setDoc(ref, { ...guest, token: 'test-refreshed-registration-token' }));
    await assertFails(getDoc(ref));
  });

  it('protects claimed installations and supports switching accounts on the same device', async () => {
    const path = 'installTokens/1234567890abcdef1234567890abcdef';
    const guest = {
      token: 'test-guest-registration-token',
      platform: 'android',
      updatedAt: serverTimestamp(),
    };
    const anonymousRef = doc(testEnv.unauthenticatedContext().firestore(), path);
    const firstRef = doc(testEnv.authenticatedContext('first').firestore(), path);
    const secondRef = doc(testEnv.authenticatedContext('second').firestore(), path);
    await assertSucceeds(setDoc(anonymousRef, guest));
    await assertFails(setDoc(firstRef, { ...guest, claimedUid: 'first' }));
    await assertSucceeds(setDoc(firstRef, {
      ...guest, claimedUid: 'first', claimedAt: serverTimestamp(),
    }));
    await assertFails(setDoc(anonymousRef, guest));
    await assertFails(setDoc(secondRef, {
      ...guest, token: 'test-unrelated-registration-token',
      claimedUid: 'second', claimedAt: serverTimestamp(),
    }));
    await assertSucceeds(setDoc(secondRef, {
      ...guest, claimedUid: 'second', claimedAt: serverTimestamp(),
    }));
    await assertSucceeds(setDoc(secondRef, {
      ...guest, token: 'test-refreshed-registration-token',
      claimedUid: 'second', claimedAt: serverTimestamp(),
    }));
  });

  it('only accepts private, bounded activity tokens for a distributed offer and its provider', async () => {
    await seed({
      'users/tech': { role: 'technician' },
      'users/shop': { role: 'workshop' },
      'users/customer': { role: 'customer' },
      'users/admin': { role: 'admin', adminLevel: 'super' },
      'jobs/job': { customerId: 'customer', offerIds: ['assigned'] },
      'jobOffers/assigned': { jobId: 'job', technicianId: 'tech', status: 'pending' },
      'jobOffers/unlisted': { jobId: 'job', technicianId: 'tech', status: 'pending' },
    });
    const ref = (uid, path) => doc(testEnv.authenticatedContext(uid).firestore(), path);
    const token = 'ab'.repeat(32);
    const device = { token: 'device-token', updatedAt: serverTimestamp() };
    const assigned = 'providerLiveActivities/assigned';
    await assertSucceeds(setDoc(ref('tech', 'userTokens/tech'), { ...device, liveActivityToken: token }));
    await assertFails(getDoc(ref('admin', 'userTokens/tech')));
    await assertFails(setDoc(ref('tech', 'userTokens/tech'), { ...device, liveActivityToken: 'invalid' }));
    await assertFails(setDoc(ref('tech', 'userTokens/tech'), { ...device, androidOverlay: 'true' }));
    await assertFails(setDoc(ref('customer', 'userTokens/customer'), { ...device, androidOverlay: true }));
    await assertSucceeds(setDoc(ref('customer', 'userTokens/customer'), device));

    await assertFails(setDoc(ref('shop', assigned), { providerId: 'shop', token }));
    await assertFails(setDoc(ref('tech', 'providerLiveActivities/unlisted'), { providerId: 'tech', token }));
    await assertSucceeds(setDoc(ref('tech', assigned), { providerId: 'tech', token }));
    await assertFails(updateDoc(ref('tech', assigned), { providerId: 'shop' }));
    await assertFails(updateDoc(ref('tech', assigned), { token: '00'.repeat(257) }));
    await assertFails(getDoc(ref('admin', assigned)));
  });

  it('super admin can read and write any user doc', async () => {
    await seed({
      'users/admin1': {
        role: 'admin',
        adminLevel: 'super',
        name: 'Admin',
        phone: '7700000001',
        walletBalance: 0,
      },
    });
    const admin = testEnv.authenticatedContext('admin1');
    const db = admin.firestore();
    await assertSucceeds(
      setDoc(doc(db, 'users/tech1'), {
        role: 'technician',
        name: 'فني',
        phone: '7700000002',
        walletBalance: 0,
        verified: false,
        verificationStatus: 'pending',
        ratingCount: 0,
      }),
    );
    await assertSucceeds(getDoc(doc(db, 'users/tech1')));
  });

  it('user cannot change protected walletBalance', async () => {
    await seed({
      'users/c1': {
        role: 'customer',
        name: 'عميل',
        phone: '7700000003',
        walletBalance: 1000,
        verified: true,
        verificationStatus: 'approved',
        ratingCount: 0,
      },
    });
    const customer = testEnv.authenticatedContext('c1');
    const db = customer.firestore();
    await assertFails(
      updateDoc(doc(db, 'users/c1'), { walletBalance: 99999 }),
    );
  });

  it('user cannot change own role', async () => {
    await seed({
      'users/c1': {
        role: 'customer',
        name: 'عميل',
        phone: '7700000003',
        walletBalance: 0,
        verified: true,
        verificationStatus: 'approved',
        ratingCount: 0,
      },
    });
    const customer = testEnv.authenticatedContext('c1');
    await assertFails(
      updateDoc(doc(customer.firestore(), 'users/c1'), { role: 'admin' }),
    );
  });

  it('limited admin cannot promote self to super admin', async () => {
    await seed({
      'users/a2': {
        role: 'admin',
        adminLevel: 'admin',
        adminPermissions: { orders: 'read' },
        name: 'Admin',
        walletBalance: 0,
      },
    });
    const db = testEnv.authenticatedContext('a2').firestore();
    await assertFails(updateDoc(doc(db, 'users/a2'), { adminLevel: 'super' }));
    await assertFails(
      updateDoc(doc(db, 'users/a2'), { adminPermissions: { users: 'write' } }),
    );
  });

  it('workshop cannot change own commissionPercent', async () => {
    await seed({
      'users/w1': {
        role: 'workshop',
        name: 'ورشة',
        walletBalance: 0,
        commissionPercent: 10,
        verified: true,
        verificationStatus: 'approved',
        ratingCount: 0,
      },
    });
    const db = testEnv.authenticatedContext('w1').firestore();
    await assertFails(updateDoc(doc(db, 'users/w1'), { commissionPercent: 0 }));
    await assertFails(updateDoc(doc(db, 'users/w1'), { carBrandIds: ['toyota'] }));
    await assertFails(updateDoc(doc(db, 'users/w1'), { carModelIds: ['toyota_corolla'] }));
    await assertSucceeds(updateDoc(doc(db, 'users/w1'), { name: 'ورشة 2' }));
  });

  it('customer cannot read technician profile', async () => {
    await seed({
      'users/c1': {
        role: 'customer',
        name: 'عميل',
        phone: '1',
        walletBalance: 0,
        verified: true,
        verificationStatus: 'approved',
        ratingCount: 0,
      },
      'users/t1': {
        role: 'technician',
        name: 'فني',
        phone: '2',
        walletBalance: 20000,
        verified: true,
        verificationStatus: 'approved',
        ratingCount: 0,
      },
    });
    const customer = testEnv.authenticatedContext('c1');
    await assertFails(getDoc(doc(customer.firestore(), 'users/t1')));
  });

  it('customer cannot complete a technician job from the client', async () => {
    await seed({
      'users/c1': {
        role: 'customer',
        name: 'عميل',
        walletBalance: 0,
        verified: true,
        verificationStatus: 'approved',
        ratingCount: 0,
      },
      'jobs/j2': {
        customerId: 'c1',
        technicianId: 't1',
        serviceId: 'towing',
        status: 'enRoute',
      },
    });
    const db = testEnv.authenticatedContext('c1').firestore();
    await assertFails(updateDoc(doc(db, 'jobs/j2'), { status: 'completed' }));
  });

  it('customer cannot assign a technician without a submitted offer', async () => {
    await seed({
      'users/c1': {
        role: 'customer',
        name: 'عميل',
        walletBalance: 0,
        verified: true,
        verificationStatus: 'approved',
        ratingCount: 0,
      },
      'jobs/j3': {
        customerId: 'c1',
        technicianId: null,
        serviceId: 'wash',
        status: 'offerPending',
      },
    });
    const db = testEnv.authenticatedContext('c1').firestore();
    await assertFails(
      updateDoc(doc(db, 'jobs/j3'), {
        technicianId: 't9',
        status: 'enRoute',
      }),
    );
  });

  it('customer can ping dispatchPingAt without changing job status', async () => {
    await seed({
      'users/c1': {
        role: 'customer',
        name: 'عميل',
        walletBalance: 0,
        verified: true,
        verificationStatus: 'approved',
        ratingCount: 0,
      },
      'jobs/jping': {
        customerId: 'c1',
        technicianId: null,
        serviceId: 'wash',
        status: 'dispatching',
      },
    });
    const db = testEnv.authenticatedContext('c1').firestore();
    await assertSucceeds(
      updateDoc(doc(db, 'jobs/jping'), { dispatchPingAt: serverTimestamp() }),
    );
    await assertFails(
      updateDoc(doc(db, 'jobs/jping'), {
        dispatchPingAt: serverTimestamp(),
        status: 'completed',
      }),
    );
  });

  it('provider cannot create a job offer', async () => {
    await seed({
      'users/t1': {
        role: 'technician',
        name: 'فني',
        walletBalance: 20000,
        verified: true,
        verificationStatus: 'approved',
        ratingCount: 0,
      },
      'jobs/joffer': {
        customerId: 'c1',
        technicianId: null,
        serviceId: 'wash',
        status: 'offerPending',
      },
    });
    const db = testEnv.authenticatedContext('t1').firestore();
    await assertFails(
      setDoc(doc(db, 'jobOffers/injected'), {
        jobId: 'joffer',
        technicianId: 't1',
        status: 'submitted',
      }),
    );
  });

  it('customer can create own job in dispatching', async () => {
    await seed({
      'users/c1': {
        role: 'customer',
        name: 'عميل',
        phone: '1',
        walletBalance: 0,
        verified: true,
        verificationStatus: 'approved',
        ratingCount: 0,
      },
    });
    const customer = testEnv.authenticatedContext('c1');
    await assertSucceeds(
      setDoc(doc(customer.firestore(), 'jobs/j1'), {
        customerId: 'c1',
        status: 'dispatching',
        serviceId: 'wash',
        technicianId: null,
      }),
    );
  });

  it('other user cannot create job for someone else', async () => {
    await seed({
      'users/c1': {
        role: 'customer',
        name: 'عميل',
        phone: '1',
        walletBalance: 0,
        verified: true,
        verificationStatus: 'approved',
        ratingCount: 0,
      },
      'users/c2': {
        role: 'customer',
        name: 'آخر',
        phone: '2',
        walletBalance: 0,
        verified: true,
        verificationStatus: 'approved',
        ratingCount: 0,
      },
    });
    const other = testEnv.authenticatedContext('c2');
    await assertFails(
      setDoc(doc(other.firestore(), 'jobs/j2'), {
        customerId: 'c1',
        status: 'dispatching',
        serviceId: 'wash',
        technicianId: null,
      }),
    );
  });

  it('unauthenticated cannot read user doc', async () => {
    await seed({
      'users/c1': {
        role: 'customer',
        name: 'عميل',
        phone: '1',
        walletBalance: 0,
        verified: true,
        verificationStatus: 'approved',
        ratingCount: 0,
      },
    });
    const anon = testEnv.unauthenticatedContext();
    await assertFails(getDoc(doc(anon.firestore(), 'users/c1')));
  });
});

// sanity: file loaded
assert.ok(rules.includes('rules_version'));
