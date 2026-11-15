# Component structure

- windows-companion/ owns the .NET host, Win32 input adapter and local approval UI. Static assets initially live in its wwwroot.
- mobile/ can house the TypeScript tooling once controller development starts. Its built files are packaged into the host.
- shared-protocol/ can hold examples and fixtures once both sides implement v1. The current spec is the contract.
- tests/ grows alongside real protocol, pairing, and input features. Use injected test adapters for automated input tests.
- docs/ holds product, architecture, design and rollout decisions.

Use the standard ASP.NET configuration providers and typed settings as options become necessary. Log startup, connectivity and pairing outcomes using the platform logger. Keep the security-sensitive path small and avoid an independent service or queue until measured needs justify it.
