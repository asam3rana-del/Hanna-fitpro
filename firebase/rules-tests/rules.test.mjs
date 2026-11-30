import { readFile } from 'node:fs/promises';
import { after, before, test } from 'node:test';
import assert from 'node:assert/strict';
import {
  initializeTestEnvironment,
  assertFails,
  assertSucceeds,
} from '@firebase/rules-unit-testing';
import {
  collection,
  deleteDoc,
  doc,
  getDoc,
  setDoc,
  updateDoc,
} from 'firebase/firestore';

const projectId = 'demo-hanna-fitness';
let env;

before(async () => {
  const rules = await readFile(new URL('../firestore.rules', import.meta.url), 'utf8');
  env = await initializeTestEnvironment({ projectId, firestore: { rules } });
  await env.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, 'gym_members/owner-device'), {
      gym: 'GYM-A', owner: true, access: 'admin',
    });
    await setDoc(doc(db, 'gym_members/manager-device'), {
      gym: 'GYM-A', access: 'manager',
    });
    await setDoc(doc(db, 'gym_members/reception-device'), {
      gym: 'GYM-A', access: 'reception',
    });
    await setDoc(doc(db, 'gyms/GYM-A/members/member-1'), {
      id: 'member-1', name: 'Sample Member', deleted: 0,
    });
    await setDoc(doc(db, 'gyms/GYM-A/expenses/expense-1'), {
      id: 'expense-1', amount: 500, deleted: 0,
    });
    await setDoc(doc(db, 'gyms/GYM-A/member_migration_batches/batch-1'), {
      id: 'batch-1', batch_id: 'batch-1', server_at: 1,
    });
  });
});

after(async () => {
  if (env) await env.cleanup();
});

test('unapproved and unauthenticated devices cannot read gym data', async () => {
  const unauth = env.unauthenticatedContext().firestore();
  const unapproved = env.authenticatedContext('unknown-device').firestore();
  await assertFails(getDoc(doc(unauth, 'gyms/GYM-A/members/member-1')));
  await assertFails(getDoc(doc(unapproved, 'gyms/GYM-A/members/member-1')));
});

test('reception can read operational records but not expenses', async () => {
  const db = env.authenticatedContext('reception-device').firestore();
  await assertSucceeds(getDoc(doc(db, 'gyms/GYM-A/members/member-1')));
  await assertFails(getDoc(doc(db, 'gyms/GYM-A/expenses/expense-1')));
});

test('reception may create a member but cannot change settings or create a financial opening balance', async () => {
  const db = env.authenticatedContext('reception-device').firestore();
  await assertSucceeds(setDoc(doc(db, 'gyms/GYM-A/members/member-2'), {
    id: 'member-2', name: 'New Member', deleted: 0,
  }));
  await assertFails(setDoc(doc(db, 'gyms/GYM-A/settings/gym-name'), { value: 'Changed' }));
  await assertFails(setDoc(doc(db, 'gyms/GYM-A/opening_balances/open-1'), {
    id: 'open-1', amount: 1000,
  }));
});

test('manager cannot create opening balances or modify user accounts', async () => {
  const db = env.authenticatedContext('manager-device').firestore();
  await assertFails(setDoc(doc(db, 'gyms/GYM-A/opening_balances/open-2'), {
    id: 'open-2', amount: 1000,
  }));
  await assertFails(setDoc(doc(db, 'gyms/GYM-A/users/user-2'), {
    id: 'user-2', username: 'new-user',
  }));
});

test('owner can manage settings and opening balances', async () => {
  const db = env.authenticatedContext('owner-device').firestore();
  await assertSucceeds(setDoc(doc(db, 'gyms/GYM-A/settings/gym-name'), { value: 'Hanna Fitness' }));
  await assertSucceeds(setDoc(doc(db, 'gyms/GYM-A/opening_balances/open-3'), {
    id: 'open-3', amount: 1000,
  }));
});

test('member migration batches are owner-created and append-only except server timestamp', async () => {
  const owner = env.authenticatedContext('owner-device').firestore();
  const manager = env.authenticatedContext('manager-device').firestore();
  const batch = doc(owner, 'gyms/GYM-A/member_migration_batches/batch-2');
  await assertSucceeds(setDoc(batch, { id: 'batch-2', batch_id: 'batch-2' }));
  await assertFails(setDoc(doc(manager, 'gyms/GYM-A/member_migration_batches/batch-3'), {
    id: 'batch-3', batch_id: 'batch-3',
  }));
  await assertSucceeds(updateDoc(batch, { server_at: 123 }));
  await assertFails(updateDoc(batch, { batch_id: 'rewritten' }));
  await assertFails(deleteDoc(batch));
});

test('reception defaults safely when access field is missing', async () => {
  await env.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), 'gym_members/legacy-device'), {
      gym: 'GYM-A',
    });
  });
  const db = env.authenticatedContext('legacy-device').firestore();
  await assertSucceeds(getDoc(doc(db, 'gyms/GYM-A/members/member-1')));
  await assertFails(getDoc(doc(db, 'gyms/GYM-A/expenses/expense-1')));
});
