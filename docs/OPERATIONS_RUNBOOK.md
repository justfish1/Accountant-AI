# ACCOUNTANT AI — Operations and Recovery Runbook

This runbook is a deployment prerequisite. It describes the controls the operator must configure and rehearse; writing the runbook does not mean those controls are already enabled.

## 1. Environment separation

Maintain separate Supabase projects and hosting environments for development, staging, and production. Never point a preview deployment at production data. Keep production data out of GitHub fixtures and automated tests.

Store all credentials in the hosting platform's encrypted secret manager. The browser receives only the Supabase project URL and publishable key. Never expose a Supabase secret/service-role key in a Next.js `NEXT_PUBLIC_*` variable, browser bundle, source repository, or support log.

## 2. Backup policy

Before production launch, record the selected Supabase plan's actual backup features, retention period, point-in-time recovery availability, and restore procedure. Do not assume a development/free project has production-grade backup retention or PITR.

Database backups do not, by themselves, prove that private Storage object bytes are recoverable. Configure and verify a separate backup/replication process for the `accounting-documents` bucket, including object metadata and retention controls.

Document owner-approved recovery objectives before launch:

- Target recovery point objective (RPO): set and approve with the business owner.
- Target recovery time objective (RTO): set and approve with the business owner.
- Backup retention and legal retention periods: set by jurisdiction and contract.

## 3. Restore rehearsal

Run a restore rehearsal in an isolated staging project before the first production customer and at a documented recurring interval.

1. Select a known database backup and a matching Storage object backup.
2. Restore into a new isolated project; never overwrite production during a rehearsal.
3. Verify organizations, memberships, companies, accounts, periods, posted journal entries, audit events, and source-document metadata.
4. Verify that every restored source-document metadata row points to an available object in the private bucket.
5. Run the database migration and pgTAP suites against the restored environment.
6. Run authenticated tests for tenant isolation, payroll document restrictions, upload reservation, verified-only reads, signed downloads, and role checks.
7. Record elapsed restore time, data loss window, failures, and corrective actions.

A successful database restore without the corresponding Storage bytes is an incomplete recovery.

## 4. Monitoring and alerting

Configure and test alerts before production:

- API health endpoint failures and sustained elevated latency.
- Frontend deployment/build failures and elevated client errors.
- Supabase database availability, connection saturation, disk/storage growth, and failed backups.
- Auth failures, repeated permission denials, and abnormal invitation/login patterns.
- Edge Function errors, verification failures, and repeated document quarantine events.
- Unusual journal posting/reversal volume and repeated period close/reopen attempts.
- Storage growth, failed object uploads, and signed-download errors.

Retain application, database, and Edge Function logs according to the approved retention policy. Do not log passwords, access tokens, secret keys, raw document contents, or unnecessary personal data.

## 5. Deployment and rollback

1. Review the exact commit and CI results.
2. Apply the ordered database migrations to staging and run the complete test suite.
3. Deploy the backend and frontend using immutable commit/image identifiers.
4. Deploy Edge Functions and verify their active versions and JWT settings.
5. Run authenticated smoke tests using synthetic users in at least two organizations.
6. Verify health checks, CORS origins, Auth redirect URLs, email templates, and Storage access.
7. Promote to production only after accounting/security sign-off and cost approval.

Do not automatically roll back database migrations that may have changed posted financial records. Prefer forward-only corrective migrations. Restore a database only under an approved incident procedure with a verified backup and reconciliation plan.

## 6. Security incident response

If a secret is exposed or unauthorized access is suspected:

1. Restrict or disable the affected account/session and remove inappropriate organization memberships.
2. Rotate the affected Supabase secret/API credentials and hosting secrets; redeploy dependent services.
3. Review Auth, API, database, Storage, and Edge Function logs for the incident window.
4. Preserve relevant audit events and evidence; do not silently edit posted accounting records.
5. Assess whether customer documents or personal data were accessed and follow the applicable legal/contractual notification process.
6. Record scope, root cause, containment, recovery, and preventive actions.

## 7. Financial-data controls

Posted journal entries remain immutable; corrections must use linked reversal/correction entries. Keep approval and posting permissions separate. Require independent human approval for statutory filings, financial statement sign-off, payments/transfers, payroll release, and other high-impact actions according to local law and the organization's control policy.

## 8. Current development limitations

The development project is not a production recovery environment. Backup/PITR settings, Storage object backup, alert delivery, restore rehearsal, load testing, independent security review, and production incident ownership have not yet been verified. Complete and evidence each control before onboarding real customer data.
