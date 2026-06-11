// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@fhenixprotocol/cofhe-contracts/FHE.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// Wraps a standard ERC20 into a confidential token.
/// shield: public ERC20 in -> encrypted balance. unshield: two-phase reveal out.
/// NOTE: skill says prefer @fhenixprotocol/fhenix-confidential-contracts (FHERC20)
/// in production; this is the educational hand-rolled version.
contract ShieldedToken {
    IERC20 public immutable underlying;
    mapping(address => euint64) private _encBalances;

    // unshield is two-phase (async FHE): request -> reveal
    struct UnshieldRequest {
        euint64 amountHandle;
        address recipient;
        bool settled;
    }
    mapping(uint256 => UnshieldRequest) public unshieldRequests;
    uint256 public nextRequestId;

    euint64 private ZERO; // reusable encrypted constant

    event Shielded(address indexed user, uint256 amount);
    event TransferConfidential(address indexed from, address indexed to);
    event UnshieldRequested(uint256 indexed requestId, address indexed recipient);
    event UnshieldSettled(uint256 indexed requestId, address indexed recipient, uint64 amount);

    constructor(IERC20 _underlying) {
        underlying = _underlying;
        ZERO = FHE.asEuint64(0);
        FHE.allowThis(ZERO);
    }

    /// Shield: amount is public here (it's a visible ERC20 transfer anyway).
    /// Privacy begins once value is inside.
    function shield(uint64 amount) external {
        require(underlying.transferFrom(msg.sender, address(this), amount), "transfer failed");

        euint64 encAmount = FHE.asEuint64(amount); // trivial enc OK: amount already public
        euint64 newBalance = FHE.add(_getBalance(msg.sender), encAmount);

        FHE.allowThis(newBalance);
        FHE.allow(newBalance, msg.sender); // user can decryptForView own balance
        _encBalances[msg.sender] = newBalance;

        emit Shielded(msg.sender, amount);
    }

    /// Confidential transfer: amount is a real secret -> InEuint64 input.
    function transferConfidential(address to, InEuint64 memory inAmount) external {
        euint64 amount = FHE.asEuint64(inAmount);

        euint64 fromBal = _getBalance(msg.sender);
        euint64 toBal = _getBalance(to);

        // Clamp to available balance — never revert on encrypted condition
        ebool canPay = FHE.lte(amount, fromBal);
        euint64 actual = FHE.select(canPay, amount, ZERO);

        euint64 newFrom = FHE.sub(fromBal, actual);
        euint64 newTo = FHE.add(toBal, actual);

        FHE.allowThis(newFrom);
        FHE.allowThis(newTo);
        FHE.allow(newFrom, msg.sender);
        FHE.allow(newTo, to);

        _encBalances[msg.sender] = newFrom;
        _encBalances[to] = newTo;

        emit TransferConfidential(msg.sender, to);
    }

    /// Unshield phase 1: deduct encrypted amount, mark it publicly decryptable.
    /// The amount becomes public at settlement — inherent to unshielding.
    function requestUnshield(InEuint64 memory inAmount) external returns (uint256 requestId) {
        euint64 amount = FHE.asEuint64(inAmount);
        euint64 bal = _getBalance(msg.sender);

        ebool canPay = FHE.lte(amount, bal);
        euint64 actual = FHE.select(canPay, amount, ZERO); // insufficient -> unshield 0

        euint64 newBal = FHE.sub(bal, actual);
        FHE.allowThis(newBal);
        FHE.allow(newBal, msg.sender);
        _encBalances[msg.sender] = newBal;

        FHE.allowThis(actual);
        FHE.allowPublic(actual); // authorize public decryption of the unshielded amount

        requestId = nextRequestId++;
        unshieldRequests[requestId] = UnshieldRequest(actual, msg.sender, false);
        emit UnshieldRequested(requestId, msg.sender);
    }

    /// Unshield phase 2: anyone may settle with a valid Threshold Network sig.
    function settleUnshield(
        uint256 requestId,
        euint64 ctHash,
        uint64 plaintext,
        bytes calldata signature
    ) external {
        UnshieldRequest storage req = unshieldRequests[requestId];
        require(!req.settled, "settled");
        // Handle-binding: prevent swapping in a different decryptable handle
        require(euint64.unwrap(ctHash) == euint64.unwrap(req.amountHandle), "wrong handle");

        FHE.verifyDecryptResult(ctHash, plaintext, signature); // reverts if invalid

        req.settled = true;
        require(underlying.transfer(req.recipient, plaintext), "transfer failed");
        emit UnshieldSettled(requestId, req.recipient, plaintext);
    }

    function balanceOf(address user) external view returns (euint64) {
        return _encBalances[user]; // handle only; decryptForView client-side
    }

    function _getBalance(address user) internal view returns (euint64) {
        euint64 bal = _encBalances[user];
        return euint64.unwrap(bal) == 0 ? ZERO : bal;
    }
}
