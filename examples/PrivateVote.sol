// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@fhenixprotocol/cofhe-contracts/FHE.sol";

/// Private yes/no vote: tallies encrypted during voting, revealed after close
/// via the allowPublic + publishDecryptResult flow.
contract PrivateVote {
    euint32 private yesTally;
    euint32 private noTally;
    euint32 private ONE; // reusable encrypted constant (gas)

    address public admin;
    bool public votingClosed;
    uint32 public revealedYes;
    uint32 public revealedNo;
    bool public resultsPublished;

    mapping(address => bool) public hasVoted;

    event Voted(address indexed voter);
    event VotingClosed();
    event ResultsPublished(uint32 yes, uint32 no);

    modifier onlyAdmin() { require(msg.sender == admin, "not admin"); _; }

    constructor() {
        admin = msg.sender;
        ONE = FHE.asEuint32(1);          // trivial encryption OK: 1 is not a secret
        yesTally = FHE.asEuint32(0);
        noTally = FHE.asEuint32(0);
        FHE.allowThis(ONE);              // persist access beyond this tx
        FHE.allowThis(yesTally);
        FHE.allowThis(noTally);
    }

    /// Vote arrives as an encrypted bool (real secret -> InEbool input struct)
    function vote(InEbool memory encryptedChoice) external {
        require(!votingClosed, "closed");
        require(!hasVoted[msg.sender], "already voted");
        hasVoted[msg.sender] = true;

        ebool choice = FHE.asEbool(encryptedChoice);

        // No branching on encrypted data: increment BOTH tallies via select.
        // Constant execution path; observer learns nothing from the tx.
        euint32 yesIncrement = FHE.select(choice, ONE, FHE.asEuint32(0));
        euint32 noIncrement  = FHE.select(choice, FHE.asEuint32(0), ONE);

        euint32 newYes = FHE.add(yesTally, yesIncrement);
        euint32 newNo  = FHE.add(noTally, noIncrement);

        // New handles -> re-grant, every time
        FHE.allowThis(newYes);
        FHE.allowThis(newNo);

        yesTally = newYes;
        noTally = newNo;

        emit Voted(msg.sender);
    }

    /// Close voting and permit public decryption of the tallies.
    /// allowPublic does NOT reveal anything yet — it only authorizes requests.
    function closeVoting() external onlyAdmin {
        require(!votingClosed, "already closed");
        votingClosed = true;
        FHE.allowPublic(yesTally);
        FHE.allowPublic(noTally);
        emit VotingClosed();
    }

    /// Anyone with valid Threshold Network signatures can publish (permissionless
    /// settlement — the signatures, not the caller, guarantee authenticity).
    function publishResults(
        euint32 yesCtHash, uint32 yesPlain, bytes calldata yesSig,
        euint32 noCtHash,  uint32 noPlain,  bytes calldata noSig
    ) external {
        require(votingClosed, "voting not closed");
        require(!resultsPublished, "already published");

        // Bind submitted handles to OUR stored tallies — otherwise a caller
        // could swap the yes/no results (both handles are publicly decryptable)
        require(euint32.unwrap(yesCtHash) == euint32.unwrap(yesTally), "wrong yes handle");
        require(euint32.unwrap(noCtHash) == euint32.unwrap(noTally), "wrong no handle");

        FHE.publishDecryptResult(yesCtHash, yesPlain, yesSig);
        FHE.publishDecryptResult(noCtHash, noPlain, noSig);

        revealedYes = yesPlain;
        revealedNo = noPlain;
        resultsPublished = true;
        emit ResultsPublished(yesPlain, noPlain);
    }
}
