# ResearchDAO Contracts

## Contents

`DisintermediatedGrants` lets ResearchDAO direct donations to grant recipients without ever holding the funds. Tokens move straight from the donor to the recipient.

1. The multisig whitelists a donor.
2. The donor approves the contract to spend an ERC20 token, then calls `donate` with a commitment amount and a grace period (in seconds, up to the contract's maximum). Nothing is transferred yet.
3. The multisig proposes grants against the donation: a recipient and an amount.
4. Once the donation's grace period has passed since the proposal, anyone can call `disburseGrant`, which transfers the amount from the donor to the recipient. Nothing pays out until someone makes that call.

During the grace period, a donor can stop payment by reducing or revoking their allowance, or by moving the tokens. That transaction must be confirmed before the grace period ends: once a grant is payable, anyone who sees the donor's pending transaction can get `disburseGrant` in ahead of it. The multisig can call `retire` to stop the contract for good.

### Limitations

- **Commitments are informational.** The commitment amount is checked against the donor's balance and allowance when donating, and emitted, but never stored or enforced. Grants are limited only by the donor's balance and allowance at disbursal time.
- **Blocked grants come back.** Revoking the allowance doesn't cancel a grant; grants never expire. If the donor approves the same token again later, even for a new donation, any blocked grant whose grace period has passed can be disbursed right away.
- **Proposals refer to donations by ID only.** Only propose against a donation whose `Donate` event has been confirmed. A proposal signed for an expected ID before then can end up attached to another donor's donation, if theirs is confirmed first, and so be paid in their token and on their grace period.
- **Grants compete for the same funds.** If several grants draw on one donor's balance and allowance, whichever is disbursed first is paid, and the rest may then fail.
- **Retirement strands pending grants.** After `retire`, no grant can be disbursed, including ones whose grace period has passed.
- **Standard ERC20 tokens only.** Fee-on-transfer and rebasing tokens aren't supported.
- **Tokens sent to the contract directly are lost.** It never holds funds and has no way to recover them. Native transfers are rejected.

## Development

Requires [Foundry](https://getfoundry.sh). Dependencies are git submodules:

```sh
git clone --recurse-submodules --shallow-submodules https://github.com/researchdao/contracts.git
# or, in an existing clone:
git submodule update --init --recursive
```

- Build: `forge build`
- Test: `forge test`. This also updates the gas snapshots in `snapshots/`, which CI checks; commit any change to them.
- Format: `forge fmt` (CI runs `forge fmt --check`)
- Coverage (must be 100% on every metric): `script/check-coverage.sh`

## Deployment

Import the deployer key into an encrypted keystore once:

```sh
cast wallet import deployer --interactive
```

Then deploy:

```sh
MULTISIG_ADDRESS=0x... MAX_DONATION_GRACE_PERIOD=<seconds> \
    forge script script/Deploy.s.sol --rpc-url <rpc-url> --account deployer --broadcast
```

The script refuses a zero multisig address and a zero grace period. Leave out `--broadcast` to simulate first.
