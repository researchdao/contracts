# ResearchDAO Contracts

## Contents

- `DisintermediatedGrants`: A contract to receive and handle ResearchDAO grants and donations. When the time comes for the governors to disperse the donated funds, they will do so by endorsing a grant proposal on the contract. The original donor then has the option to veto the grant and withdraw their funds. If they choose not to do so, the grant is automatically approved after a grace period has passed. This legally absolves the ResearchDAO of custodial responsibility, as the funds can be considered transferred from the donor to the beneficiary, directly. Any reporting responsibilities lie with the donor and the recipient.

## Development

Requires [Foundry](https://getfoundry.sh). Dependencies are git submodules:

```sh
git clone --recurse-submodules --shallow-submodules https://github.com/researchdao/contracts.git
# or, in an existing clone:
git submodule update --init --recursive
```

- Build: `forge build`
- Test: `forge test`
- Format: `forge fmt` (CI runs `forge fmt --check`)
- Coverage (must be 100% on every metric): `script/check-coverage.sh`

## Deployment

Import the deployer key into an encrypted keystore once:

```sh
cast wallet import deployer --interactive
```

Then deploy:

```sh
MULTISIG_ADDRESS=0x... MAX_DONATION_GRACE_PERIOD=<blocks> \
    forge script script/Deploy.s.sol --rpc-url <rpc-url> --account deployer --broadcast
```

The script refuses a zero multisig address and a zero grace period. Leave out `--broadcast` to simulate first.
