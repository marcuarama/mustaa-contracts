// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {OwnableUpgradeable} from "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";

interface IComplianceAllowListV3 {
    function isAllowed(address account) external view returns (bool);
}

/**
 * @title YachtOwnershipV3
 * @notice Tranche-based ownership rights per yacht with compliance-gated minting and transfer.
 */
contract YachtOwnershipV3 is Initializable, OwnableUpgradeable, UUPSUpgradeable {
    error NotAllowed(address user);
    error InvalidTrancheCount();
    error PurchaseAlreadyProcessed(uint256 offchainPurchaseId);
    error YachtCapExceeded(bytes32 yachtPublicId, uint256 attemptedTotal, uint256 cap);
    error TransferDisabled();
    error InvalidYachtCap();

    IComplianceAllowListV3 public allowList;
    bool public transferEnabled;

    mapping(bytes32 => uint256) private _yachtCaps;
    mapping(bytes32 => uint256) private _yachtTotalTranches;
    mapping(bytes32 => mapping(address => uint256)) private _trancheBalances;
    mapping(uint256 => bool) private _processedPurchaseIds;

    event YachtCapSet(bytes32 indexed yachtPublicId, uint256 cap);
    event TrancheMinted(
        bytes32 indexed yachtPublicId,
        address indexed recipient,
        uint256 trancheCount,
        uint256 indexed offchainPurchaseId
    );
    event TrancheTransferred(bytes32 indexed yachtPublicId, address indexed from, address indexed to, uint256 trancheCount);
    event TransferEnabledUpdated(bool enabled);
    event AllowListUpdated(address indexed allowList);

    constructor() {
        _disableInitializers();
    }

    function initialize(address owner_, address allowListAddress_) external initializer {
        __Ownable_init();
        __UUPSUpgradeable_init();
        _transferOwnership(owner_);
        allowList = IComplianceAllowListV3(allowListAddress_);
        transferEnabled = false;
    }

    function _authorizeUpgrade(address newImplementation) internal override onlyOwner {}

    function setAllowList(address allowListAddress_) external onlyOwner {
        allowList = IComplianceAllowListV3(allowListAddress_);
        emit AllowListUpdated(allowListAddress_);
    }

    function setYachtCap(bytes32 yachtPublicId, uint256 cap) external onlyOwner {
        if (cap == 0) revert InvalidYachtCap();
        if (_yachtTotalTranches[yachtPublicId] > cap) {
            revert YachtCapExceeded(yachtPublicId, _yachtTotalTranches[yachtPublicId], cap);
        }
        _yachtCaps[yachtPublicId] = cap;
        emit YachtCapSet(yachtPublicId, cap);
    }

    function setTransferEnabled(bool enabled) external onlyOwner {
        transferEnabled = enabled;
        emit TransferEnabledUpdated(enabled);
    }

    function mintTranche(
        address to,
        bytes32 yachtPublicId,
        uint8 trancheCount,
        uint256 offchainPurchaseId
    ) external onlyOwner {
        if (!allowList.isAllowed(to)) revert NotAllowed(to);
        if (trancheCount == 0) revert InvalidTrancheCount();
        if (_processedPurchaseIds[offchainPurchaseId]) revert PurchaseAlreadyProcessed(offchainPurchaseId);

        uint256 newTotal = _yachtTotalTranches[yachtPublicId] + trancheCount;
        uint256 cap = _yachtCaps[yachtPublicId];
        if (cap > 0 && newTotal > cap) revert YachtCapExceeded(yachtPublicId, newTotal, cap);

        _processedPurchaseIds[offchainPurchaseId] = true;
        _yachtTotalTranches[yachtPublicId] = newTotal;
        _trancheBalances[yachtPublicId][to] += trancheCount;

        emit TrancheMinted(yachtPublicId, to, trancheCount, offchainPurchaseId);
    }

    function transferTranche(bytes32 yachtPublicId, address to, uint256 trancheCount) external {
        if (!transferEnabled) revert TransferDisabled();
        if (!allowList.isAllowed(msg.sender)) revert NotAllowed(msg.sender);
        if (!allowList.isAllowed(to)) revert NotAllowed(to);
        if (trancheCount == 0) revert InvalidTrancheCount();

        uint256 senderBalance = _trancheBalances[yachtPublicId][msg.sender];
        if (senderBalance < trancheCount) revert InvalidTrancheCount();

        unchecked {
            _trancheBalances[yachtPublicId][msg.sender] = senderBalance - trancheCount;
        }
        _trancheBalances[yachtPublicId][to] += trancheCount;

        emit TrancheTransferred(yachtPublicId, msg.sender, to, trancheCount);
    }

    function trancheBalanceOf(address owner, bytes32 yachtPublicId) external view returns (uint256) {
        return _trancheBalances[yachtPublicId][owner];
    }

    function totalTranchesForYacht(bytes32 yachtPublicId) external view returns (uint256) {
        return _yachtTotalTranches[yachtPublicId];
    }

    function yachtCap(bytes32 yachtPublicId) external view returns (uint256) {
        return _yachtCaps[yachtPublicId];
    }

    function purchaseProcessed(uint256 offchainPurchaseId) external view returns (bool) {
        return _processedPurchaseIds[offchainPurchaseId];
    }
}
