//SPDX-License-Identifier:MIT
pragma solidity 0.8.22;

library Errors {
    error ZeroAddress();
    error ZeroAmount();
    error NotGrantOwner();
    error InvalidBatchId();
    error InsufficientClaimAmount();
    error NoStart();
    error BatchPause();

    //Merkel Airdrop
    error RootNotSet();
    error AlreadyVerified();
    error BadProof();
    error BadParams();

}