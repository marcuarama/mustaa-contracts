// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {OwnableUpgradeable} from "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";

/**
 * @title YachtPassportRegistry
 * @notice Canonical registry for yacht identity, metadata pointers and web3 config.
 */
contract YachtPassportRegistry is Initializable, OwnableUpgradeable, UUPSUpgradeable {
    error PassportAlreadyExists(bytes32 yachtPublicId);
    error PassportNotFound(bytes32 yachtPublicId);
    error InvalidConfig();

    struct Passport {
        bool exists;
        string metadataURI;
        bytes32 metadataHash;
        address ownershipContract;
        address entitlementContract;
        address revenueVaultContract;
        uint8 ownerWeeksCap;
        uint8 termYears;
        uint16 priorityWindowDays;
        uint16 exchangeFeeBps;
        uint16 aumFeeBps;
    }

    mapping(bytes32 => Passport) private _passports;

    event PassportCreated(
        bytes32 indexed yachtPublicId,
        string metadataURI,
        bytes32 metadataHash,
        address indexed ownershipContract,
        address indexed entitlementContract
    );
    event PassportMetadataUpdated(bytes32 indexed yachtPublicId, string metadataURI, bytes32 metadataHash);
    event YachtConfigUpdated(
        bytes32 indexed yachtPublicId,
        uint8 ownerWeeksCap,
        uint8 termYears,
        uint16 priorityWindowDays,
        uint16 exchangeFeeBps,
        uint16 aumFeeBps
    );
    event RevenueVaultUpdated(bytes32 indexed yachtPublicId, address indexed revenueVaultContract);
    event OwnershipContractUpdated(bytes32 indexed yachtPublicId, address indexed ownershipContract);
    event EntitlementContractUpdated(bytes32 indexed yachtPublicId, address indexed entitlementContract);

    constructor() {
        _disableInitializers();
    }

    function initialize(address owner_) external initializer {
        __Ownable_init();
        __UUPSUpgradeable_init();
        _transferOwnership(owner_);
    }

    function _authorizeUpgrade(address newImplementation) internal override onlyOwner {}

    function createPassport(
        bytes32 yachtPublicId,
        string calldata metadataURI,
        bytes32 metadataHash,
        address ownershipContract,
        address entitlementContract
    ) external onlyOwner {
        if (_passports[yachtPublicId].exists) revert PassportAlreadyExists(yachtPublicId);
        _passports[yachtPublicId] = Passport({
            exists: true,
            metadataURI: metadataURI,
            metadataHash: metadataHash,
            ownershipContract: ownershipContract,
            entitlementContract: entitlementContract,
            revenueVaultContract: address(0),
            ownerWeeksCap: 6,
            termYears: 5,
            priorityWindowDays: 90,
            exchangeFeeBps: 0,
            aumFeeBps: 0
        });

        emit PassportCreated(yachtPublicId, metadataURI, metadataHash, ownershipContract, entitlementContract);
        emit YachtConfigUpdated(yachtPublicId, 6, 5, 90, 0, 0);
    }

    function updatePassportMetadata(
        bytes32 yachtPublicId,
        string calldata metadataURI,
        bytes32 metadataHash
    ) external onlyOwner {
        Passport storage passport = _requirePassport(yachtPublicId);
        passport.metadataURI = metadataURI;
        passport.metadataHash = metadataHash;
        emit PassportMetadataUpdated(yachtPublicId, metadataURI, metadataHash);
    }

    function setYachtConfig(
        bytes32 yachtPublicId,
        uint8 ownerWeeksCap,
        uint8 termYears,
        uint16 priorityWindowDays,
        uint16 exchangeFeeBps,
        uint16 aumFeeBps
    ) external onlyOwner {
        if (ownerWeeksCap == 0 || termYears == 0 || exchangeFeeBps + aumFeeBps > 10_000) revert InvalidConfig();
        Passport storage passport = _requirePassport(yachtPublicId);
        passport.ownerWeeksCap = ownerWeeksCap;
        passport.termYears = termYears;
        passport.priorityWindowDays = priorityWindowDays;
        passport.exchangeFeeBps = exchangeFeeBps;
        passport.aumFeeBps = aumFeeBps;
        emit YachtConfigUpdated(yachtPublicId, ownerWeeksCap, termYears, priorityWindowDays, exchangeFeeBps, aumFeeBps);
    }

    function setRevenueVaultContract(bytes32 yachtPublicId, address revenueVaultContract) external onlyOwner {
        Passport storage passport = _requirePassport(yachtPublicId);
        passport.revenueVaultContract = revenueVaultContract;
        emit RevenueVaultUpdated(yachtPublicId, revenueVaultContract);
    }

    function setOwnershipContract(bytes32 yachtPublicId, address ownershipContract) external onlyOwner {
        Passport storage passport = _requirePassport(yachtPublicId);
        passport.ownershipContract = ownershipContract;
        emit OwnershipContractUpdated(yachtPublicId, ownershipContract);
    }

    function setEntitlementContract(bytes32 yachtPublicId, address entitlementContract) external onlyOwner {
        Passport storage passport = _requirePassport(yachtPublicId);
        passport.entitlementContract = entitlementContract;
        emit EntitlementContractUpdated(yachtPublicId, entitlementContract);
    }

    function getPassport(
        bytes32 yachtPublicId
    )
        external
        view
        returns (
            bool exists,
            string memory metadataURI,
            bytes32 metadataHash,
            address ownershipContract,
            address entitlementContract,
            address revenueVaultContract,
            uint8 ownerWeeksCap,
            uint8 termYears,
            uint16 priorityWindowDays,
            uint16 exchangeFeeBps,
            uint16 aumFeeBps
        )
    {
        Passport memory p = _passports[yachtPublicId];
        return (
            p.exists,
            p.metadataURI,
            p.metadataHash,
            p.ownershipContract,
            p.entitlementContract,
            p.revenueVaultContract,
            p.ownerWeeksCap,
            p.termYears,
            p.priorityWindowDays,
            p.exchangeFeeBps,
            p.aumFeeBps
        );
    }

    function getYachtConfig(
        bytes32 yachtPublicId
    )
        external
        view
        returns (
            uint8 ownerWeeksCap,
            uint8 termYears,
            uint16 priorityWindowDays,
            uint16 exchangeFeeBps,
            uint16 aumFeeBps
        )
    {
        Passport memory p = _passports[yachtPublicId];
        if (!p.exists) revert PassportNotFound(yachtPublicId);
        return (p.ownerWeeksCap, p.termYears, p.priorityWindowDays, p.exchangeFeeBps, p.aumFeeBps);
    }

    function ownershipContractOf(bytes32 yachtPublicId) external view returns (address) {
        Passport memory p = _passports[yachtPublicId];
        if (!p.exists) revert PassportNotFound(yachtPublicId);
        return p.ownershipContract;
    }

    function entitlementContractOf(bytes32 yachtPublicId) external view returns (address) {
        Passport memory p = _passports[yachtPublicId];
        if (!p.exists) revert PassportNotFound(yachtPublicId);
        return p.entitlementContract;
    }

    function revenueVaultOf(bytes32 yachtPublicId) external view returns (address) {
        Passport memory p = _passports[yachtPublicId];
        if (!p.exists) revert PassportNotFound(yachtPublicId);
        return p.revenueVaultContract;
    }

    function _requirePassport(bytes32 yachtPublicId) internal view returns (Passport storage) {
        Passport storage p = _passports[yachtPublicId];
        if (!p.exists) revert PassportNotFound(yachtPublicId);
        return p;
    }
}
