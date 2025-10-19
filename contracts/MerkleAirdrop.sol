//SPDX-License-Identifier:MIT
pragma solidity 0.8.22;

import {MerkleProof} from "@openzeppelin/contracts/utils/cryptography/MerkleProof.sol";
import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";

import "contracts/libraries/Errors.sol";

interface IAirdropVesting {
    function batches(uint16) external view returns (uint64,uint64,uint64,uint64,uint16);
    function grant(bytes32 grantId, address account, uint16 batchId, uint128 amount) external;
}

contract MerkleAirdrop is AccessControl, Pausable, ReentrancyGuard{
    using SafeCast for uint256;
     // roles
    bytes32 public constant TEAM_ROLE = keccak256("TEAM_ROLE");
    bytes32 public constant PAUSE_CONTROLLER_ROLE = keccak256("PAUSE_CONTROLLER_ROLE");

    IAirdropVesting public immutable vesting;

    address public immutable pauseController;

    mapping(uint16 => bytes32) public merkleRoots;
    mapping(uint16 => mapping(uint256 => uint256)) private verifiedBitmap; 

    event RootUpdated(uint16 indexed batchId, bytes32 root);
    event Verified(uint16 indexed batchId, uint256 index, address account, uint128 amount, bytes32 grantId);

    constructor(address vesting_, address pauseController_) {
        if (vesting_ == address(0) || pauseController_ == address(0)) {
            revert Errors.ZeroAddress();
        }
        vesting = IAirdropVesting(vesting_);

        pauseController = pauseController_;
        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _grantRole(TEAM_ROLE, msg.sender);
        _grantRole(PAUSE_CONTROLLER_ROLE, pauseController);
    }

    function setRoot(uint16 batchId, bytes32 root) external onlyRole(TEAM_ROLE){
        if(root == bytes32(0)){
            revert Errors.BadParams();
        }
        merkleRoots[batchId] = root;
        emit RootUpdated(batchId, root);
    }

    function _slotAndMask(uint16 batchId, uint256 index) internal pure returns (bytes32 loc, uint256 mask)
    {
     assembly {
            let w := shr(8, index)
            let b := and(index, 0xff)
            mask  := shl(b, 1)

            mstore(0x00, and(batchId, 0xffff))
            mstore(0x20, verifiedBitmap.slot)
            let outer := keccak256(0x00, 0x40)

            mstore(0x00, w)
            mstore(0x20, outer)
            loc := keccak256(0x00, 0x40)
        }
    }

    function isVerified(uint16 batchId, uint256 index) external view returns (bool yes) {
        (bytes32 loc, uint256 mask) = _slotAndMask(batchId, index);
        assembly { yes := iszero(iszero(and(sload(loc), mask))) }
    }


    function _setVerified(uint16 batchId, uint256 index) internal {
        (bytes32 loc, uint256 mask) = _slotAndMask(batchId, index);
        assembly {
            let word := sload(loc)
            if iszero(iszero(and(word, mask))) {
                mstore(0x00, 0x118fd7b8) // error AlreadyVerified() selector
                revert(0x1c, 0x04)
            }
            sstore(loc, or(word, mask))
        }
    }

    function verify(uint16 batchId, uint256 index, address account, uint128 amount, bytes32[] calldata proof) external whenNotPaused nonReentrant{
        if(account == address(0)){
            revert Errors.ZeroAddress();
        }
        if(amount == 0){
            revert Errors.ZeroAmount();
        }
        bytes32 root = merkleRoots[batchId];
        if(root == bytes32(0)){
            revert Errors.RootNotSet();
        }
        //We don't need those variables but start, so put padx to receive those vars we don't care
        (uint64 pad1,uint64 start,uint64 pad3, uint64 pad4, uint16 pad5) =  vesting.batches(batchId);
        if(block.timestamp.toUint64() < start){
            revert Errors.NoStart();
        }

        bytes32 leaf = keccak256(abi.encodePacked(index,account,batchId,amount));
        if(!MerkleProof.verify(proof, root, leaf)){
            revert Errors.BadProof();
        }
        
        _setVerified(batchId, index);

        bytes32 grantId = keccak256(abi.encodePacked("LYF/airdrop", batchId, index, account, amount));
        vesting.grant(grantId, account, batchId, amount);

        emit Verified(batchId, index, account, amount, grantId);
    }

    function pause() external onlyRole(PAUSE_CONTROLLER_ROLE) { _pause(); }

    function unpause() external onlyRole(PAUSE_CONTROLLER_ROLE) { _unpause(); }

    fallback() external payable {revert()};

    receive() external payable {revert()};
}