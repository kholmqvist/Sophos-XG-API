# Sophos Firewall - Adding a Blackhole Route via API

## Configuration REST API (v23+, OpenAPI 3.0)

Base URL: `https://<firewall-hostname>:4444/api/firewall-config/v1`

Endpoint: `POST /routing/static-unicast-routes/ipv4`

Authentication: Bearer token generated under **Administration > API access** in the firewall web admin console.

```json
{
  "name": "b-10_10_10_0-24",
  "destinationAddressIpv4": "10.10.10.0",
  "cidr": 24,
  "interface": {
    "name": "Blackhole"
  },
  "metric": 0,
  "administrativeDistance": 1,
  "description": "Blackhole 2026-12-23"
}
```

### cURL Example

```bash
curl -k -X POST "https://<firewall-hostname>:4444/api/firewall-config/v1/routing/static-unicast-routes/ipv4" \
  -H "Authorization: Bearer <api-key>" \
  -H "Content-Type: application/json" \
  -H "Accept: application/json" \
  -d '{
    "name": "b-10_10_10_0-24",
    "destinationAddressIpv4": "10.10.10.0",
    "cidr": 24,
    "interface": { "name": "Blackhole" },
    "metric": 0,
    "administrativeDistance": 1,
    "description": "Blackhole 2026-12-23"
  }'
```

### Schema & Response Notes

- `name`: Required, 1–20 characters containing only letters, digits, underscore (`_`), and hyphen (`-`) with no leading/trailing spaces. Using `b-<ip_with_underscores>-<cidr>` stays within 20 characters even for `255.255.255.255/32` (`b-255_255_255_255-32`).
- `cidr`: Integer `0`–`32` (no dotted subnet mask conversion needed).
- `interface.name`: Set to `"Blackhole"` for IPv4 blackhole routes.
- `description`: Optional string, max 255 characters.
- Status codes:
  - `201` — Route created.
  - `400` — Invalid request (`{ "error": "badRequest", "message": "..." }`).
  - `401` / `403` — Authentication / authorization failure.
  - `409` — Conflict / route already exists (`{ "error": "resourceConflict", "message": "..." }`).
  - `500` — Internal server error.

## Legacy XML API (v18–v22)

Endpoint: `POST /webconsole/APIController`

```xml
<Set operation="add">
  <UnicastRoute>
    <IPFamily>IPv4</IPFamily>
    <DestinationIP>10.10.10.0</DestinationIP>
    <Netmask>255.255.255.0</Netmask>
    <Interface>Blackhole</Interface>
    <Blackhole>Enable</Blackhole>
    <Distance>0</Distance>
    <AdministrativeDistance>1</AdministrativeDistance>
    <Status>ON</Status>
    <Description>Blackhole</Description>
  </UnicastRoute>
</Set>
```

## References

- [Sophos Firewall Configuration REST API documentation](https://docs.sophos.com/nsg/sophos-firewall/rest-api/index.html)
