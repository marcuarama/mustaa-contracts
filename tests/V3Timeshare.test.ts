import { expect } from "chai";
import { ethers, upgrades } from "hardhat";
import { time } from "@nomicfoundation/hardhat-network-helpers";

describe("V3 Timeshare Stack", function () {
  let owner: any;
  let owner1: any;
  let owner2: any;
  let outsider: any;

  let compliance: any;
  let passport: any;
  let ownership: any;
  let entitlement: any;
  let revenue: any;

  const YACHT_PUBLIC_ID = ethers.encodeBytes32String("YACHT_ALPHA");

  beforeEach(async function () {
    [owner, owner1, owner2, outsider] = await ethers.getSigners();

    const ComplianceAllowListV3 = await ethers.getContractFactory("ComplianceAllowListV3");
    compliance = await upgrades.deployProxy(
      ComplianceAllowListV3,
      [await owner.getAddress()],
      { initializer: "initialize", unsafeAllow: ["delegatecall", "constructor"] }
    );

    const YachtPassportRegistry = await ethers.getContractFactory("YachtPassportRegistry");
    passport = await upgrades.deployProxy(
      YachtPassportRegistry,
      [await owner.getAddress()],
      { initializer: "initialize", unsafeAllow: ["delegatecall", "constructor"] }
    );

    const YachtOwnershipV3 = await ethers.getContractFactory("YachtOwnershipV3");
    ownership = await upgrades.deployProxy(
      YachtOwnershipV3,
      [await owner.getAddress(), await compliance.getAddress()],
      { initializer: "initialize", unsafeAllow: ["delegatecall", "constructor"] }
    );

    const EntitlementManagerV3 = await ethers.getContractFactory("EntitlementManagerV3");
    entitlement = await upgrades.deployProxy(
      EntitlementManagerV3,
      [await owner.getAddress(), await ownership.getAddress(), await passport.getAddress()],
      { initializer: "initialize", unsafeAllow: ["delegatecall", "constructor"] }
    );

    const RevenueVaultV3 = await ethers.getContractFactory("RevenueVaultV3");
    revenue = await upgrades.deployProxy(
      RevenueVaultV3,
      [await owner.getAddress(), await ownership.getAddress(), await passport.getAddress(), await compliance.getAddress()],
      { initializer: "initialize", unsafeAllow: ["delegatecall", "constructor"] }
    );

    await compliance.allowAndApprove(await owner.getAddress());
    await compliance.allowAndApprove(await owner1.getAddress());
    await compliance.allowAndApprove(await owner2.getAddress());
  });

  describe("YachtOwnershipV3", function () {
    it("enforces cap, idempotent purchase id, and transfer toggle", async function () {
      await ownership.setYachtCap(YACHT_PUBLIC_ID, 6);
      await ownership.mintTranche(await owner1.getAddress(), YACHT_PUBLIC_ID, 2, 1001);
      expect(await ownership.trancheBalanceOf(await owner1.getAddress(), YACHT_PUBLIC_ID)).to.equal(2);

      await expect(
        ownership.mintTranche(await owner1.getAddress(), YACHT_PUBLIC_ID, 1, 1001)
      ).to.be.revertedWithCustomError(ownership, "PurchaseAlreadyProcessed");

      await expect(
        ownership.connect(owner1).transferTranche(YACHT_PUBLIC_ID, await owner2.getAddress(), 1)
      ).to.be.revertedWithCustomError(ownership, "TransferDisabled");

      await ownership.setTransferEnabled(true);
      await ownership.connect(owner1).transferTranche(YACHT_PUBLIC_ID, await owner2.getAddress(), 1);
      expect(await ownership.trancheBalanceOf(await owner1.getAddress(), YACHT_PUBLIC_ID)).to.equal(1);
      expect(await ownership.trancheBalanceOf(await owner2.getAddress(), YACHT_PUBLIC_ID)).to.equal(1);
    });
  });

  describe("EntitlementManagerV3", function () {
    it("issues years, enforces claim count, and supports release policy", async function () {
      await passport.createPassport(
        YACHT_PUBLIC_ID,
        "ipfs://yacht-alpha/passport.json",
        ethers.keccak256(ethers.toUtf8Bytes("passport-v1")),
        await ownership.getAddress(),
        await entitlement.getAddress()
      );
      await passport.setYachtConfig(YACHT_PUBLIC_ID, 6, 5, 90, 500, 200);

      await ownership.setYachtCap(YACHT_PUBLIC_ID, 6);
      await ownership.mintTranche(await owner1.getAddress(), YACHT_PUBLIC_ID, 2, 2001);
      await ownership.mintTranche(await owner2.getAddress(), YACHT_PUBLIC_ID, 1, 2002);

      const now = await time.latest();
      const currentYear = Math.floor(now / (365 * 24 * 60 * 60)) + 1970;
      const issueYear = currentYear + 1;

      await entitlement.issueYear(YACHT_PUBLIC_ID, issueYear);
      await entitlement.connect(owner1).claimWeek(YACHT_PUBLIC_ID, issueYear, 10);
      await entitlement.connect(owner1).claimWeek(YACHT_PUBLIC_ID, issueYear, 11);

      await expect(
        entitlement.connect(owner1).claimWeek(YACHT_PUBLIC_ID, issueYear, 12)
      ).to.be.revertedWithCustomError(entitlement, "NotEntitled");

      await expect(
        entitlement.releaseUnclaimed(YACHT_PUBLIC_ID, issueYear, 20)
      ).to.be.revertedWithCustomError(entitlement, "WeekNotClaimableYet");

      const week = 20;
      const yearStart = (issueYear - 1970) * 365 * 24 * 60 * 60;
      const weekStart = yearStart + (week - 1) * 7 * 24 * 60 * 60;
      const releaseAt = weekStart - 90 * 24 * 60 * 60;

      await time.increaseTo(releaseAt + 1);
      await entitlement.releaseUnclaimed(YACHT_PUBLIC_ID, issueYear, week);

      await expect(
        entitlement.connect(owner2).claimWeek(YACHT_PUBLIC_ID, issueYear, week)
      ).to.be.revertedWithCustomError(entitlement, "WeekAlreadyReleased");
    });
  });

  describe("RevenueVaultV3", function () {
    it("records revenue, closes month with fees, and tracks claims", async function () {
      await passport.createPassport(
        YACHT_PUBLIC_ID,
        "ipfs://yacht-alpha/passport.json",
        ethers.keccak256(ethers.toUtf8Bytes("passport-v1")),
        await ownership.getAddress(),
        await entitlement.getAddress()
      );
      await passport.setYachtConfig(YACHT_PUBLIC_ID, 6, 5, 90, 500, 200);

      await ownership.setYachtCap(YACHT_PUBLIC_ID, 6);
      await ownership.mintTranche(await owner1.getAddress(), YACHT_PUBLIC_ID, 2, 3001);
      await ownership.mintTranche(await owner2.getAddress(), YACHT_PUBLIC_ID, 4, 3002);

      const sourceRef = ethers.keccak256(ethers.toUtf8Bytes("booking-abc"));
      await revenue.recordCharterRevenue(YACHT_PUBLIC_ID, 2026, 1, 100_000, sourceRef);

      await expect(
        revenue.recordCharterRevenue(YACHT_PUBLIC_ID, 2026, 1, 10_000, sourceRef)
      ).to.be.revertedWithCustomError(revenue, "SourceAlreadyRecorded");

      await revenue.closeMonth(YACHT_PUBLIC_ID, 2026, 1);
      const settlement = await revenue.getSettlement(YACHT_PUBLIC_ID, 2026, 1);
      expect(settlement.grossAmount).to.equal(100_000);
      expect(settlement.exchangeFeeAmount).to.equal(5_000);
      expect(settlement.aumFeeAmount).to.equal(2_000);
      expect(settlement.ownerNetAmount).to.equal(93_000);

      expect(
        await revenue.pendingOwnerRevenue(YACHT_PUBLIC_ID, 2026, 1, await owner1.getAddress())
      ).to.equal(31_000);
      expect(
        await revenue.pendingOwnerRevenue(YACHT_PUBLIC_ID, 2026, 1, await owner2.getAddress())
      ).to.equal(62_000);

      await revenue.connect(owner1).claimOwnerRevenue(YACHT_PUBLIC_ID, 2026, 1);
      await expect(
        revenue.connect(owner1).claimOwnerRevenue(YACHT_PUBLIC_ID, 2026, 1)
      ).to.be.revertedWithCustomError(revenue, "NoClaimableRevenue");

      await expect(
        revenue.connect(outsider).claimOwnerRevenue(YACHT_PUBLIC_ID, 2026, 1)
      ).to.be.revertedWithCustomError(revenue, "NotAllowed");
    });
  });
});
