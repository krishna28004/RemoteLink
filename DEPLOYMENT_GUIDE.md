# Deployment guide

## Private staging

From the repository, run scripts/Test-Staging.ps1 with .NET 10 and Node 24. It builds signaling, runs registry checks, and starts a loopback signaling instance on port 5098 with an isolated registry and an ephemeral secret. The authenticated harness checks room routing and signaling. The process closes when the harness finishes. This is reproducible staging validation without public access. Existing WebRtcMediaChecks.mjs verifies local browser media separately.

## Controlled beta design

Deploy signaling behind an HTTPS/WSS proxy with a stable browser origin and an explicitly configured upstream. Keep the registry on persistent storage and verify encrypted backup, restore and rollback before use. Keep provisioning and TURN secrets separate. Provision coturn using the existing example as a starting point, with public relay addresses, TLS, caps and denied private peer networks. Validate certificates and an actual relay allocation. Monitor health, auth failures, session counts, direct/relay ratio and relay egress. Test service restart with the same signing and registry state.

Cost model: fixed compute, domain and backup storage plus relay egress. A stream averaging 1.5 Mbps transfers approximately 0.675 GB of payload per hour per transmitting direction, before protocol overhead. Multiply measured billable egress by the approved provider rate. Provider, regions, tariffs, resource sizing and budget require an approved deployment decision. No public beta resources were provisioned for this milestone.

### Example beta budget

Pricing checked on 21 November 2026. An illustrative DigitalOcean Basic 2 GiB VM lists for USD 12 per month with 2,000 GiB of outbound transfer included. Weekly VM backups at 20% add about USD 2.40 per month. Domain registration, taxes and any separate storage are additional. This is an example of roughly USD 14.40 per month before those items, with no capacity guarantee. [VM and backup pricing](https://www.digitalocean.com/pricing/droplets)

A sustained 1.5 Mbps one-way relayed stream accounts for about 0.63 GiB of media payload per hour. At 300 hours per month, that is about 189 GiB before overhead. Additional outbound transfer beyond the provider allowance is listed at USD 0.01 per GiB, or USD 1 for each extra 100 GiB. Measure actual usage and provisioning constraints before deciding on a provider. [Bandwidth billing](https://docs.digitalocean.com/platform/billing/bandwidth/)
