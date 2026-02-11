// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {OwnableUpgradeable} from "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";

interface IYachtOwnershipSnapshot {
    function trancheBalanceOf(address owner, bytes32 yachtPublicId) external view returns (uint256);
    function totalTranchesForYacht(bytes32 yachtPublicId) external view returns (uint256);
}

interface IYachtConfigSource {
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
        );
}

interface IComplianceAllowList {
    function isAllowed(address account) external view returns (bool);
}

/**
 * @title RevenueVaultV3
 * @notice Monthly settlement ledger and owner claim accounting per yacht.
 */
contract RevenueVaultV3 is Initializable, OwnableUpgradeable, UUPSUpgradeable {
    error InvalidMonth(uint8 month);
    error SettlementClosed(bytes32 yachtPublicId, uint16 year, uint8 month);
    error SettlementNotClosed(bytes32 yachtPublicId, uint16 year, uint8 month);
    error SourceAlreadyRecorded(bytes32 sourceKey);
    error NotAllowed(address user);
    error NoClaimableRevenue(bytes32 yachtPublicId, uint16 year, uint8 month, address account);

    struct Settlement {
        uint256 grossAmount;
        uint256 exchangeFeeAmount;
        uint256 aumFeeAmount;
        uint256 ownerNetAmount;
        uint256 totalTrancheSnapshot;
        bool closed;
    }

    IYachtOwnershipSnapshot public ownership;
    IYachtConfigSource public configSource;
    IComplianceAllowList public allowList;

    mapping(bytes32 => mapping(uint16 => mapping(uint8 => Settlement))) private _settlements;
    mapping(bytes32 => bool) private _recordedSources;
    mapping(bytes32 => mapping(uint16 => mapping(uint8 => mapping(address => uint256)))) private _claimedByOwner;

    event OwnershipContractUpdated(address indexed ownership);
    event ConfigSourceUpdated(address indexed configSource);
    event AllowListUpdated(address indexed allowList);
    event RevenueRecorded(
        bytes32 indexed yachtPublicId,
        uint16 indexed year,
        uint8 indexed month,
        uint256 amount,
        bytes32 sourceRef
    );
    event MonthClosed(
        bytes32 indexed yachtPublicId,
        uint16 indexed year,
        uint8 indexed month,
        uint256 grossAmount,
        uint256 exchangeFeeAmount,
        uint256 aumFeeAmount,
        uint256 ownerNetAmount,
        uint256 totalTrancheSnapshot
    );
    event OwnerRevenueClaimed(
        bytes32 indexed yachtPublicId,
        uint16 indexed year,
        uint8 indexed month,
        address owner,
        uint256 amount
    );

    constructor() {
        _disableInitializers();
    }

    function initialize(address owner_, address ownership_, address configSource_, address allowList_) external initializer {
        __Ownable_init();
        __UUPSUpgradeable_init();
        _transferOwnership(owner_);
        ownership = IYachtOwnershipSnapshot(ownership_);
        configSource = IYachtConfigSource(configSource_);
        allowList = IComplianceAllowList(allowList_);
    }

    function _authorizeUpgrade(address newImplementation) internal override onlyOwner {}

    function setOwnershipContract(address ownership_) external onlyOwner {
        ownership = IYachtOwnershipSnapshot(ownership_);
        emit OwnershipContractUpdated(ownership_);
    }

    function setConfigSource(address configSource_) external onlyOwner {
        configSource = IYachtConfigSource(configSource_);
        emit ConfigSourceUpdated(configSource_);
    }

    function setAllowList(address allowList_) external onlyOwner {
        allowList = IComplianceAllowList(allowList_);
        emit AllowListUpdated(allowList_);
    }

    function recordCharterRevenue(
        bytes32 yachtPublicId,
        uint16 year,
        uint8 month,
        uint256 amount,
        bytes32 sourceRef
    ) external onlyOwner {
        _validateMonth(month);
        Settlement storage s = _settlements[yachtPublicId][year][month];
        if (s.closed) revert SettlementClosed(yachtPublicId, year, month);

        bytes32 sourceKey = keccak256(abi.encodePacked(yachtPublicId, year, month, sourceRef));
        if (_recordedSources[sourceKey]) revert SourceAlreadyRecorded(sourceKey);
        _recordedSources[sourceKey] = true;

        s.grossAmount += amount;
        emit RevenueRecorded(yachtPublicId, year, month, amount, sourceRef);
    }

    function closeMonth(bytes32 yachtPublicId, uint16 year, uint8 month) external onlyOwner {
        _validateMonth(month);
        Settlement storage s = _settlements[yachtPublicId][year][month];
        if (s.closed) revert SettlementClosed(yachtPublicId, year, month);

        (, , , uint16 exchangeFeeBps, uint16 aumFeeBps) = configSource.getYachtConfig(yachtPublicId);
        uint256 exchangeFeeAmount = (s.grossAmount * exchangeFeeBps) / 10_000;
        uint256 aumFeeAmount = (s.grossAmount * aumFeeBps) / 10_000;
        uint256 ownerNetAmount = s.grossAmount - exchangeFeeAmount - aumFeeAmount;
        uint256 totalTrancheSnapshot = ownership.totalTranchesForYacht(yachtPublicId);

        s.exchangeFeeAmount = exchangeFeeAmount;
        s.aumFeeAmount = aumFeeAmount;
        s.ownerNetAmount = ownerNetAmount;
        s.totalTrancheSnapshot = totalTrancheSnapshot;
        s.closed = true;

        emit MonthClosed(
            yachtPublicId,
            year,
            month,
            s.grossAmount,
            exchangeFeeAmount,
            aumFeeAmount,
            ownerNetAmount,
            totalTrancheSnapshot
        );
    }

    function claimOwnerRevenue(bytes32 yachtPublicId, uint16 year, uint8 month) external {
        _validateMonth(month);
        if (!allowList.isAllowed(msg.sender)) revert NotAllowed(msg.sender);

        Settlement storage s = _settlements[yachtPublicId][year][month];
        if (!s.closed) revert SettlementNotClosed(yachtPublicId, year, month);

        uint256 totalTranches = s.totalTrancheSnapshot;
        uint256 trancheBalance = ownership.trancheBalanceOf(msg.sender, yachtPublicId);
        if (totalTranches == 0 || trancheBalance == 0) {
            revert NoClaimableRevenue(yachtPublicId, year, month, msg.sender);
        }

        uint256 entitled = (s.ownerNetAmount * trancheBalance) / totalTranches;
        uint256 claimedAlready = _claimedByOwner[yachtPublicId][year][month][msg.sender];
        if (entitled <= claimedAlready) revert NoClaimableRevenue(yachtPublicId, year, month, msg.sender);

        uint256 claimable = entitled - claimedAlready;
        _claimedByOwner[yachtPublicId][year][month][msg.sender] = entitled;

        emit OwnerRevenueClaimed(yachtPublicId, year, month, msg.sender, claimable);
    }

    function pendingOwnerRevenue(
        bytes32 yachtPublicId,
        uint16 year,
        uint8 month,
        address owner
    ) external view returns (uint256) {
        Settlement memory s = _settlements[yachtPublicId][year][month];
        if (!s.closed || s.totalTrancheSnapshot == 0) return 0;

        uint256 trancheBalance = ownership.trancheBalanceOf(owner, yachtPublicId);
        if (trancheBalance == 0) return 0;

        uint256 entitled = (s.ownerNetAmount * trancheBalance) / s.totalTrancheSnapshot;
        uint256 claimedAlready = _claimedByOwner[yachtPublicId][year][month][owner];
        if (entitled <= claimedAlready) return 0;
        return entitled - claimedAlready;
    }

    function getSettlement(
        bytes32 yachtPublicId,
        uint16 year,
        uint8 month
    ) external view returns (Settlement memory) {
        return _settlements[yachtPublicId][year][month];
    }

    function _validateMonth(uint8 month) internal pure {
        if (month == 0 || month > 12) revert InvalidMonth(month);
    }
}
