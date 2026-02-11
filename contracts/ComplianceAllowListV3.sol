// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {OwnableUpgradeable} from "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";

/**
 * @title ComplianceAllowListV3
 * @notice Allowlist with explicit KYC state for compliance-gated participation.
 */
contract ComplianceAllowListV3 is Initializable, OwnableUpgradeable, UUPSUpgradeable {
    mapping(address => bool) private _allowed;
    mapping(address => bool) private _kycApproved;

    event UserAllowed(address indexed user);
    event UserDisallowed(address indexed user);
    event KycStatusUpdated(address indexed user, bool approved);

    constructor() {
        _disableInitializers();
    }

    function initialize(address owner_) external initializer {
        __Ownable_init();
        __UUPSUpgradeable_init();
        _transferOwnership(owner_);
    }

    function _authorizeUpgrade(address newImplementation) internal override onlyOwner {}

    function allowUser(address user) external onlyOwner {
        if (!_allowed[user]) {
            _allowed[user] = true;
            emit UserAllowed(user);
        }
    }

    function disallowUser(address user) external onlyOwner {
        if (_allowed[user]) {
            _allowed[user] = false;
            emit UserDisallowed(user);
        }
    }

    function setKycApproved(address user, bool approved) external onlyOwner {
        _kycApproved[user] = approved;
        emit KycStatusUpdated(user, approved);
    }

    function allowAndApprove(address user) external onlyOwner {
        if (!_allowed[user]) {
            _allowed[user] = true;
            emit UserAllowed(user);
        }
        if (!_kycApproved[user]) {
            _kycApproved[user] = true;
            emit KycStatusUpdated(user, true);
        }
    }

    function isAllowed(address account) public view returns (bool) {
        return _allowed[account] && _kycApproved[account];
    }

    function isRawAllowed(address account) external view returns (bool) {
        return _allowed[account];
    }

    function isKycApproved(address account) external view returns (bool) {
        return _kycApproved[account];
    }
}
