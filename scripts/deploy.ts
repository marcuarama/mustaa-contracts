import { ethers, upgrades, network } from "hardhat";
import { mkdirSync, writeFileSync } from "fs";
import { join } from "path";

type MustaaLaunchNetwork = "lukso_testnet" | "lukso_mainnet";

interface DeploymentArtifact {
  generatedAt: string;
  network: {
    hardhatNetwork: string;
    launchNetwork: MustaaLaunchNetwork;
    chainId: number;
  };
  owner: string;
  deployer: string;
  contracts: {
    complianceAllowListV3: string;
    yachtPassportRegistry: string;
    yachtOwnershipV3: string;
    entitlementManagerV3: string;
    revenueVaultV3: string;
  };
  implementations: {
    complianceAllowListV3: string;
    yachtPassportRegistry: string;
    yachtOwnershipV3: string;
    entitlementManagerV3: string;
    revenueVaultV3: string;
  };
  proxyAdmin: string;
  mustaaFullImport: {
    launchNetwork: MustaaLaunchNetwork;
    passportContract: string;
    ownershipContract: string;
    entitlementContract: string;
    revenueVaultContract: string;
    complianceAllowlistContract: string;
  };
}

function toLaunchNetwork(networkName: string): MustaaLaunchNetwork {
  if (networkName.toLowerCase().includes("mainnet")) return "lukso_mainnet";
  return "lukso_testnet";
}

async function main() {
  const [deployer] = await ethers.getSigners();
  const deployerAddress = await deployer.getAddress();
  const ownerAddress = process.env.V3_OWNER_ADDRESS?.trim() || deployerAddress;

  const providerNetwork = await ethers.provider.getNetwork();
  const chainId = Number(providerNetwork.chainId);
  const launchNetwork = toLaunchNetwork(network.name);

  console.log("Deploying Mustaa V3 stack...");
  console.log(`Network: ${network.name} (chainId=${chainId})`);
  console.log(`Deployer: ${deployerAddress}`);
  console.log(`Owner: ${ownerAddress}`);

  const ComplianceAllowListV3 = await ethers.getContractFactory("ComplianceAllowListV3");
  const complianceAllowListV3 = await upgrades.deployProxy(
    ComplianceAllowListV3,
    [ownerAddress],
    { initializer: "initialize", unsafeAllow: ["delegatecall", "constructor"] }
  );
  await complianceAllowListV3.waitForDeployment();

  const YachtPassportRegistry = await ethers.getContractFactory("YachtPassportRegistry");
  const yachtPassportRegistry = await upgrades.deployProxy(
    YachtPassportRegistry,
    [ownerAddress],
    { initializer: "initialize", unsafeAllow: ["delegatecall", "constructor"] }
  );
  await yachtPassportRegistry.waitForDeployment();

  const YachtOwnershipV3 = await ethers.getContractFactory("YachtOwnershipV3");
  const yachtOwnershipV3 = await upgrades.deployProxy(
    YachtOwnershipV3,
    [ownerAddress, await complianceAllowListV3.getAddress()],
    { initializer: "initialize", unsafeAllow: ["delegatecall", "constructor"] }
  );
  await yachtOwnershipV3.waitForDeployment();

  const EntitlementManagerV3 = await ethers.getContractFactory("EntitlementManagerV3");
  const entitlementManagerV3 = await upgrades.deployProxy(
    EntitlementManagerV3,
    [ownerAddress, await yachtOwnershipV3.getAddress(), await yachtPassportRegistry.getAddress()],
    { initializer: "initialize", unsafeAllow: ["delegatecall", "constructor"] }
  );
  await entitlementManagerV3.waitForDeployment();

  const RevenueVaultV3 = await ethers.getContractFactory("RevenueVaultV3");
  const revenueVaultV3 = await upgrades.deployProxy(
    RevenueVaultV3,
    [
      ownerAddress,
      await yachtOwnershipV3.getAddress(),
      await yachtPassportRegistry.getAddress(),
      await complianceAllowListV3.getAddress(),
    ],
    { initializer: "initialize", unsafeAllow: ["delegatecall", "constructor"] }
  );
  await revenueVaultV3.waitForDeployment();

  const complianceAllowListV3Address = await complianceAllowListV3.getAddress();
  const yachtPassportRegistryAddress = await yachtPassportRegistry.getAddress();
  const yachtOwnershipV3Address = await yachtOwnershipV3.getAddress();
  const entitlementManagerV3Address = await entitlementManagerV3.getAddress();
  const revenueVaultV3Address = await revenueVaultV3.getAddress();

  const deployment: DeploymentArtifact = {
    generatedAt: new Date().toISOString(),
    network: {
      hardhatNetwork: network.name,
      launchNetwork,
      chainId,
    },
    owner: ownerAddress,
    deployer: deployerAddress,
    contracts: {
      complianceAllowListV3: complianceAllowListV3Address,
      yachtPassportRegistry: yachtPassportRegistryAddress,
      yachtOwnershipV3: yachtOwnershipV3Address,
      entitlementManagerV3: entitlementManagerV3Address,
      revenueVaultV3: revenueVaultV3Address,
    },
    implementations: {
      complianceAllowListV3: await upgrades.erc1967.getImplementationAddress(complianceAllowListV3Address),
      yachtPassportRegistry: await upgrades.erc1967.getImplementationAddress(yachtPassportRegistryAddress),
      yachtOwnershipV3: await upgrades.erc1967.getImplementationAddress(yachtOwnershipV3Address),
      entitlementManagerV3: await upgrades.erc1967.getImplementationAddress(entitlementManagerV3Address),
      revenueVaultV3: await upgrades.erc1967.getImplementationAddress(revenueVaultV3Address),
    },
    proxyAdmin: await upgrades.erc1967.getAdminAddress(complianceAllowListV3Address),
    mustaaFullImport: {
      launchNetwork,
      passportContract: yachtPassportRegistryAddress,
      ownershipContract: yachtOwnershipV3Address,
      entitlementContract: entitlementManagerV3Address,
      revenueVaultContract: revenueVaultV3Address,
      complianceAllowlistContract: complianceAllowListV3Address,
    },
  };

  const outputDir = join(process.cwd(), "deployments", "v3");
  mkdirSync(outputDir, { recursive: true });
  const timestamp = deployment.generatedAt.replace(/[:.]/g, "-");
  const networkSlug = network.name.toLowerCase();
  const outputPath = join(outputDir, `${networkSlug}-${timestamp}.json`);
  const latestPath = join(outputDir, `latest-${networkSlug}.json`);

  const serialized = `${JSON.stringify(deployment, null, 2)}\n`;
  writeFileSync(outputPath, serialized, "utf8");
  writeFileSync(latestPath, serialized, "utf8");

  console.log(`\nDeployment artifact written: ${outputPath}`);
  console.log(`Latest deployment pointer: ${latestPath}`);
  console.log("\nCopy this payload into Mustaa admin import:");
  console.log(JSON.stringify(deployment.mustaaFullImport, null, 2));
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
