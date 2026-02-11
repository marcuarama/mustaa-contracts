// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {OwnableUpgradeable} from "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";

interface IYachtOwnershipV3 {
    function trancheBalanceOf(address owner, bytes32 yachtPublicId) external view returns (uint256);
    function totalTranchesForYacht(bytes32 yachtPublicId) external view returns (uint256);
}

interface IYachtPassportRegistry {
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

/**
 * @title EntitlementManagerV3
 * @notice Manages annual owner usage rights (1 tranche = 1 week/year).
 */
contract EntitlementManagerV3 is Initializable, OwnableUpgradeable, UUPSUpgradeable {
    error YearAlreadyIssued(bytes32 yachtPublicId, uint16 year);
    error YearNotIssued(bytes32 yachtPublicId, uint16 year);
    error InvalidIsoWeek(uint16 isoWeek);
    error NotEntitled(address account, bytes32 yachtPublicId);
    error WeekAlreadyClaimed(bytes32 yachtPublicId, uint16 year, uint16 isoWeek);
    error WeekAlreadyReleased(bytes32 yachtPublicId, uint16 year, uint16 isoWeek);
    error WeekNotClaimableYet(bytes32 yachtPublicId, uint16 year, uint16 isoWeek, uint256 releaseAt);
    error YearExpired(bytes32 yachtPublicId, uint16 year);
    error YearNotExpiredYet(bytes32 yachtPublicId, uint16 year, uint16 currentYear);
    error TermOutOfRange(bytes32 yachtPublicId, uint16 year);
    error OwnerCapExceeded(bytes32 yachtPublicId, uint256 totalTranches, uint256 ownerWeeksCap);

    struct YearState {
        bool issued;
        bool expired;
    }

    IYachtOwnershipV3 public ownership;
    IYachtPassportRegistry public passportRegistry;

    // Year term starts on first issueYear() call per yacht.
    mapping(bytes32 => uint16) public termStartYear;
    mapping(bytes32 => mapping(uint16 => YearState)) public yearState;
    mapping(bytes32 => mapping(uint16 => mapping(address => uint16))) public claimsByOwner;
    mapping(bytes32 => mapping(uint16 => mapping(uint16 => address))) public weekClaimedBy;
    mapping(bytes32 => mapping(uint16 => mapping(uint16 => bool))) public weekReleasedToCharter;

    event OwnershipContractUpdated(address indexed ownership);
    event PassportRegistryUpdated(address indexed registry);
    event YearIssued(bytes32 indexed yachtPublicId, uint16 indexed year);
    event WeekClaimed(bytes32 indexed yachtPublicId, uint16 indexed year, uint16 indexed isoWeek, address owner);
    event WeekReleased(bytes32 indexed yachtPublicId, uint16 indexed year, uint16 indexed isoWeek);
    event YearExpiredEvent(bytes32 indexed yachtPublicId, uint16 indexed year);

    constructor() {
        _disableInitializers();
    }

    function initialize(address owner_, address ownership_, address passportRegistry_) external initializer {
        __Ownable_init();
        __UUPSUpgradeable_init();
        _transferOwnership(owner_);
        ownership = IYachtOwnershipV3(ownership_);
        passportRegistry = IYachtPassportRegistry(passportRegistry_);
    }

    function _authorizeUpgrade(address newImplementation) internal override onlyOwner {}

    function setOwnershipContract(address ownership_) external onlyOwner {
        ownership = IYachtOwnershipV3(ownership_);
        emit OwnershipContractUpdated(ownership_);
    }

    function setPassportRegistry(address registry_) external onlyOwner {
        passportRegistry = IYachtPassportRegistry(registry_);
        emit PassportRegistryUpdated(registry_);
    }

    function issueYear(bytes32 yachtPublicId, uint16 year) external onlyOwner {
        (uint8 ownerWeeksCap, uint8 termYears, , , ) = passportRegistry.getYachtConfig(yachtPublicId);
        if (yearState[yachtPublicId][year].issued) revert YearAlreadyIssued(yachtPublicId, year);

        uint256 totalTranches = ownership.totalTranchesForYacht(yachtPublicId);
        if (totalTranches > ownerWeeksCap) revert OwnerCapExceeded(yachtPublicId, totalTranches, ownerWeeksCap);

        uint16 startYear = termStartYear[yachtPublicId];
        if (startYear == 0) {
            termStartYear[yachtPublicId] = year;
        } else {
            uint16 lastValidYear = startYear + termYears - 1;
            if (year < startYear || year > lastValidYear) revert TermOutOfRange(yachtPublicId, year);
        }

        yearState[yachtPublicId][year] = YearState({issued: true, expired: false});
        emit YearIssued(yachtPublicId, year);
    }

    function claimWeek(bytes32 yachtPublicId, uint16 year, uint16 isoWeek) external {
        if (isoWeek == 0 || isoWeek > 53) revert InvalidIsoWeek(isoWeek);

        YearState memory state = yearState[yachtPublicId][year];
        if (!state.issued) revert YearNotIssued(yachtPublicId, year);
        if (state.expired) revert YearExpired(yachtPublicId, year);
        if (weekReleasedToCharter[yachtPublicId][year][isoWeek]) revert WeekAlreadyReleased(yachtPublicId, year, isoWeek);
        if (weekClaimedBy[yachtPublicId][year][isoWeek] != address(0)) revert WeekAlreadyClaimed(yachtPublicId, year, isoWeek);

        uint256 trancheBalance = ownership.trancheBalanceOf(msg.sender, yachtPublicId);
        if (trancheBalance == 0) revert NotEntitled(msg.sender, yachtPublicId);

        uint16 usedClaims = claimsByOwner[yachtPublicId][year][msg.sender];
        if (usedClaims >= trancheBalance) revert NotEntitled(msg.sender, yachtPublicId);

        claimsByOwner[yachtPublicId][year][msg.sender] = usedClaims + 1;
        weekClaimedBy[yachtPublicId][year][isoWeek] = msg.sender;
        emit WeekClaimed(yachtPublicId, year, isoWeek, msg.sender);
    }

    function releaseUnclaimed(bytes32 yachtPublicId, uint16 year, uint16 isoWeek) external onlyOwner {
        if (isoWeek == 0 || isoWeek > 53) revert InvalidIsoWeek(isoWeek);
        YearState memory state = yearState[yachtPublicId][year];
        if (!state.issued) revert YearNotIssued(yachtPublicId, year);
        if (state.expired) revert YearExpired(yachtPublicId, year);

        if (weekClaimedBy[yachtPublicId][year][isoWeek] != address(0)) {
            revert WeekAlreadyClaimed(yachtPublicId, year, isoWeek);
        }

        (, , uint16 priorityWindowDays, , ) = passportRegistry.getYachtConfig(yachtPublicId);
        uint256 weekStart = _weekStartTimestamp(year, isoWeek);
        uint256 releaseAt = weekStart > uint256(priorityWindowDays) * 1 days
            ? weekStart - uint256(priorityWindowDays) * 1 days
            : 0;
        if (block.timestamp < releaseAt) {
            revert WeekNotClaimableYet(yachtPublicId, year, isoWeek, releaseAt);
        }

        weekReleasedToCharter[yachtPublicId][year][isoWeek] = true;
        emit WeekReleased(yachtPublicId, year, isoWeek);
    }

    function expireYear(bytes32 yachtPublicId, uint16 year) external onlyOwner {
        YearState storage state = yearState[yachtPublicId][year];
        if (!state.issued) revert YearNotIssued(yachtPublicId, year);
        uint16 currentYear = uint16(block.timestamp / 365 days + 1970);
        if (year >= currentYear) revert YearNotExpiredYet(yachtPublicId, year, currentYear);

        state.expired = true;
        emit YearExpiredEvent(yachtPublicId, year);
    }

    function _weekStartTimestamp(uint16 year, uint16 isoWeek) internal pure returns (uint256) {
        // Approximate week start timestamp from Jan 1st.
        // Enough for policy gating where exact day boundaries are managed off-chain.
        uint256 yearStart = (uint256(year) - 1970) * 365 days;
        return yearStart + (uint256(isoWeek) - 1) * 7 days;
    }
}
