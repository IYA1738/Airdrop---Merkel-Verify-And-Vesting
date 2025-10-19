//SPDX-License-Identifier:MIT
pragma solidity 0.8.22;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import "@openzeppelin/contracts/utils/math/Math.sol";

import "contracts/libraries/Errors.sol";

contract AirdropVesting is ReentrancyGuard, Pausable,AccessControl {
    using SafeERC20 for IERC20;
    using SafeCast for uint256;

    bytes32 public constant TEAM_ROLE  = keccak256("TEAM_ROLE");  
    bytes32 public constant GRANTOR_ROLE = keccak256("GRANTOR_ROLE"); 
    bytes32 public constant PAUSE_CONTROLLER_ROLE = keccak256("PAUSE_CONTROLLER_ROLE");  

    uint16 private batchesId;

    struct Batch {
        uint64 instantAt;
        uint64 start;
        uint64 cliff;
        uint64 duration;
        uint16 instantBps;
    }
    
    struct Grant {
    //30bytes , 2bytes left space of the slot
        address account;   
        uint64  revokedAt;   
        uint16  batchId;

        uint128 amount;      
        uint128 claimed;   
    }
    mapping(bytes32 => Grant) grants;
    mapping(address => bytes32[]) public grantOfAccount;
    mapping(uint16 => Batch) public batches;
    mapping(uint16 => uint256) public totalGrantedByBatch;
    mapping(uint16 => uint256) public totalClaimedByBatch;
    mapping(uint16 => bool) public isPauseBatch;

    address public immutable funder; //Vault contract
    address public immutable pauseController;
    address public grantor; //Merkel Verify contract, can be change to other verify method like ZK in the future
    address public immutable LYFToken;

    event AddedBatch(uint16 indexed batchId,uint64 instantAt, uint64 start, uint64 cliff, uint64 duration, uint16 instantBps);
    event PausedBatch(uint16 indexed batchId);
    event UnpausedBatch(uint16 indexed batchId);
    event Granted(bytes32 grantId, address indexed account, uint16 batchId, uint128 amount);
    event Claimed(address indexed user, uint128 amount);

    // * This function intentionally skips parameter/existence/business checks because:
    //* 1) It is callable only by GRANTOR_ROLE (e.g., the Merkle verifier), which already validates and deduplicates inputs;
    //* 2) Only the trusted GRANTOR_ROLE contract can reach this function; no EOA or untrusted contract can call it;
    //* 3) To avoid redundant checks and save gas, we only persist state and emit events here (idempotency/anti-overwrite are enforced upstream).
    function grant(bytes32 grantId, address account, uint16 batchId, uint128 amount) external whenNotPaused onlyRole(GRANTOR_ROLE){
       //no need to check paras, GRANTOR_ROLE already did checks
       if(isPauseBatch[batchId]){
        revert Errors.BatchPause();
       } 
       Grant storage g  = grants[grantId];
        //The other variables will be initialized to 0
        g.account = account;
        g.batchId = batchId;
        g.amount = amount;
        totalGrantedByBatch[batchId] += amount;
        grantOfAccount[account].push(grantId);
        
        emit Granted(grantId, account, batchId, amount);
    }

    function claim(bytes32 grantId) external whenNotPaused nonReentrant{
        Grant storage g = grants[grantId];
        if(isPauseBatch[g.batchId]){
            revert Errors.BatchPause();
        }
        if(block.timestamp.toUint64() < batches[g.batchId].start){
            revert Errors.NoStart();
        }
        if(g.account != msg.sender){ //At the same time, it checks whether grant exists, 
            revert Errors.NotGrantOwner(); 
        }
        uint256 claimableAmount = claimable(grantId);
        if(claimableAmount == 0){
            revert Errors.InsufficientClaimAmount();
        }
        totalClaimedByBatch[g.batchId] += claimableAmount;
        g.claimed += claimableAmount;
        IERC20(LYFToken).safeTransferFrom(funder, g.account,claimableAmount); //Directly transfer from Vault contract
        emit Claimed(msg.sender, claimableAmount);
    }
    function claimable(bytes32 grantId) public view returns(uint256){
        Grant memory g = grants[grantId];
         if(block.timestamp.toUint64() < batches[g.batchId].start){
            return 0;
        }
        Batch memory b = batches[g.batchId];

        uint64 now64 = block.timestamp.toUint64();
        uint256 instantAmount = Math.mulDiv(g.amount, b.instantBps, 10_000, Math.Rounding.Down);
        uint256 vestingAmount = g.amount - instantAmount;
        uint256 claimableAmount = 0;
        if(now64 >= b.instantAt){
            claimableAmount += instantAmount;
        }
        if(now64 >= b.start + b.cliff){
            if(b.duration == 0){
                claimableAmount += vestingAmount;
            } else{
                uint64 timeEnd = b.start + b.duration;
            // Business precondition: claim() is only callable after start,
            // so no underflow here: business logic ensures now64 >= b.start
            uint64 timeDiff = now64 >= timeEnd ? b.duration : (now64 - b.start); 
            claimableAmount += Math.mulDiv(vestingAmount, timeDiff, b.duration, Math.Rounding.Down);
            }
        }
        return claimableAmount > g.claimed ? claimableAmount - g.claimed : 0;
    }

    function pauseBatch(uint16 batchId, bool pauseOrNot) external onlyRole(TEAM_ROLE){
        isPauseBatch[batchId] = pauseOrNot;
        if(pauseOrNot){
            emit PausedBatch(batchId);
        }
        else{
            emit UnpausedBatch(batchId);
        }
    }
    function addBatch(uint64 instantAt, uint64 start, uint64 cliff, uint64 duration, uint16 instantBps) external whenNotPaused onlyRole(TEAM_ROLE){
        Batch storage batch = batches[batchesId];
        unchecked {
            batchesId++;
        }

        batch.instantAt = instantAt;
        batch.start = start;
        batch.cliff = cliff;
        batch.duration = duration;
        batch.instantBps = instantBps;

        emit AddedBatch(batchesId - 1, instantAt, start, cliff, duration, instantBps);
    }

    //-------------------Pause---------------------
    function pause() external onlyRole(PAUSE_CONTROLLER_ROLE) {
        _pause();
    }

    function unpause() external onlyRole(PAUSE_CONTROLLER_ROLE) {
        _unpause();
    }

    constructor(address funder_, address grantor_ , address pauseController_, address token){
        if(funder_ == address(0) || grantor_ == address(0) || pauseController_ == address(0)){
            revert Errors.ZeroAddress();
        }
        funder = funder_;
        pauseController = pauseController_;
        grantor = grantor_;

        batchesId = 0;

        LYFToken = token;

        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _grantRole(TEAM_ROLE, msg.sender);
        _grantRole(GRANTOR_ROLE, grantor);
    }

}