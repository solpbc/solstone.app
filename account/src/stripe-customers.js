import { getEntitlement, listStripeCustomersByAccount } from './db.js';
import { getSubscription } from './stripe.js';

// The Stripe customer a sign-in's subscription belongs to, or null when none of the sign-in's
// customers holds it. With only one customer there is nothing to ask Stripe.
export async function stripeCustomerForSubscription(env, { accountId, subscriptionRef = '' }) {
  const customers = await listStripeCustomersByAccount(env.DB, { accountId });
  if (customers.length <= 1) return customers[0] || null;
  if (!subscriptionRef) return null;
  const subscription = await getSubscription(env, subscriptionRef);
  return customers.find((row) => row.stripe_customer_id === subscription?.customer) || null;
}

// A service's entitlement and the customer to manage it under.
export async function serviceStripeCustomer(env, { accountId, service }) {
  const entitlement = await getEntitlement(env.DB, { accountId, service });
  const subscriptionRef = entitlement?.source === 'stripe' ? entitlement.source_ref || '' : '';
  return { entitlement, customer: await stripeCustomerForSubscription(env, { accountId, subscriptionRef }) };
}
