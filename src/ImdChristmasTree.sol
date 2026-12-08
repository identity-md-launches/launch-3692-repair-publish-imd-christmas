// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Shared Christmas tree; all monetary obligations are pull balances.
contract ImdChristmasTree {
    enum FailureRule {
        // Refund the exact gift contribution at entry shortfall or settlement timeout.
        RefundBuyers,
        // Reserved legacy value. An indefinite settlement window is unsupported.
        KeepOpen
    }
    enum Outcome {
        Pending,
        Settled,
        Refunding
    }

    struct Ornament {
        address owner;
        uint8 kind;
        uint24 color;
        uint16 slot;
        string wish;
    }

    struct Wish {
        address author;
        string wish;
    }

    error Unauthorized();
    error InvalidAddress();
    error Frozen();
    error InvalidConfiguration();
    error UnsupportedFailureRule();
    error NotOpen();
    error InvalidSlot();
    error SlotTaken();
    error InvalidKind();
    error WrongPrice();
    error WishTooLong();
    error EmptyWish();
    error AlreadyEntered();
    error SettlementUnavailable();
    error InvalidWishId();
    error DuplicateWish();
    error RefundUnavailable();
    error NothingToClaim();
    error TransferFailed();
    error Reentrant();

    event OwnershipTransferStarted(address indexed owner, address indexed pendingOwner);
    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);
    event DeadlineSet(uint256 deadline);
    event JudgeSet(address indexed judge);
    event WinnerSharesSet(uint16[10] shares);
    event SettlementWindowSet(uint256 window);
    event FailureRuleSet(FailureRule rule);
    event JudgingPolicySet(bytes32 indexed digest, string uri);
    event SlotDataSet(uint16 version, bytes32 digest);
    event Launched();
    event OrnamentBought(
        uint16 indexed slot, address indexed buyer, uint8 kind, uint24 color, string wish, address indexed referrer
    );
    event WishSubmitted(uint256 indexed wishId, address indexed author, string wish);
    event Settled(uint256[10] wishIds, uint256 amount);
    event RefundingStarted();
    event ShortfallDeclared(address indexed judge);
    event RefundCredited(address indexed buyer, uint256 amount);
    event Claimed(address indexed account, uint256 amount);

    uint16 public constant SLOT_COUNT = 10_000;
    uint256 public constant MAX_WISH_BYTES = 280;
    /// @notice Longest sales period: the entry deadline is at most this far ahead when set and at launch.
    uint256 public constant MAX_DEADLINE_DELAY = 366 days;
    /// @notice Longest settlement window, so timeout refunds always open in bounded time.
    uint256 public constant MAX_SETTLEMENT_WINDOW = 365 days;

    address public immutable feeBeneficiary;
    address public owner;
    address public pendingOwner;
    uint256 public deadline;
    address public judge;
    uint16[10] public winnerSharesBps;
    uint256 public settlementWindow;
    FailureRule public failureRule;
    bool public failureRuleConfigured;
    bytes32 public judgingPolicySha256;
    string public judgingPolicyURI;
    uint16 public slotDataVersion;
    bytes32 public slotDataSha256;
    bool public launched;
    Outcome public outcome;

    uint256 public treasury;
    uint256 public totalClaimable;
    mapping(address => uint256) public claimable;
    mapping(address => uint256) public treasuryContribution;
    mapping(address => bool) public hasWish;
    mapping(uint16 => Ornament) public ornaments;
    mapping(address => uint16[]) private ownedSlots;
    uint16[] private soldSlots;
    Wish[] private wishes;
    bool private payingClaim;

    constructor(address initialOwner) {
        if (initialOwner == address(0)) revert InvalidAddress();
        feeBeneficiary = initialOwner;
        owner = initialOwner;
        emit OwnershipTransferred(address(0), initialOwner);
    }

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized();
        _;
    }

    modifier beforeLaunch() {
        if (launched) revert Frozen();
        _;
    }

    modifier duringSales() {
        if (!launched || block.timestamp >= deadline) revert NotOpen();
        _;
    }

    modifier outsideClaim() {
        if (payingClaim) revert Reentrant();
        _;
    }

    function transferOwnership(address nextOwner) external outsideClaim onlyOwner {
        if (nextOwner == address(0)) revert InvalidAddress();
        pendingOwner = nextOwner;
        emit OwnershipTransferStarted(owner, nextOwner);
    }

    function acceptOwnership() external outsideClaim {
        if (msg.sender != pendingOwner) revert Unauthorized();
        address previous = owner;
        owner = msg.sender;
        pendingOwner = address(0);
        emit OwnershipTransferred(previous, msg.sender);
    }

    function setDeadline(uint256 value) external outsideClaim onlyOwner beforeLaunch {
        if (value <= block.timestamp || value - block.timestamp > MAX_DEADLINE_DELAY) revert InvalidConfiguration();
        deadline = value;
        emit DeadlineSet(value);
    }

    /// @notice The judge directs the whole gift pool at settlement, so the role is kept apart from
    /// the owner, a nominated owner and the fee beneficiary. launch() checks the separation again.
    function setJudge(address value) external outsideClaim onlyOwner beforeLaunch {
        if (value == address(0) || _holdsOwnerRole(value)) revert InvalidConfiguration();
        judge = value;
        emit JudgeSet(value);
    }

    function setWinnerSharesBps(uint16[10] calldata shares) external outsideClaim onlyOwner beforeLaunch {
        uint256 sum = 0;
        for (uint256 i; i < 10; ++i) {
            sum += shares[i];
        }
        if (sum != 10_000) revert InvalidConfiguration();
        winnerSharesBps = shares;
        emit WinnerSharesSet(shares);
    }

    function setSettlementWindow(uint256 value) external outsideClaim onlyOwner beforeLaunch {
        if (value == 0 || value > MAX_SETTLEMENT_WINDOW) revert InvalidConfiguration();
        settlementWindow = value;
        emit SettlementWindowSet(value);
    }

    /// @notice Select treasury refunds at the entry deadline if fewer than ten
    /// entries exist, or at settlement timeout in all other unsettled cases.
    /// Only the caller's original gift contribution (60% or 85% per purchase) is refundable.
    function setFailureRule(FailureRule value) external outsideClaim onlyOwner beforeLaunch {
        if (value != FailureRule.RefundBuyers) revert UnsupportedFailureRule();
        failureRule = value;
        failureRuleConfigured = true;
        emit FailureRuleSet(value);
    }

    /// @notice Commit to the exact published judging criteria and policy bytes via SHA-256.
    /// @param uri Optional location of the published document. The digest is authoritative.
    function setJudgingPolicy(bytes32 digest, string calldata uri) external outsideClaim onlyOwner beforeLaunch {
        if (digest == bytes32(0)) revert InvalidConfiguration();
        judgingPolicySha256 = digest;
        judgingPolicyURI = uri;
        emit JudgingPolicySet(digest, uri);
    }

    function setSlotData(uint16 version, bytes32 digest) external outsideClaim onlyOwner beforeLaunch {
        if (version == 0 || digest == bytes32(0)) revert InvalidConfiguration();
        slotDataVersion = version;
        slotDataSha256 = digest;
        emit SlotDataSet(version, digest);
    }

    function slotData() external view returns (uint16 version, bytes32 digest) {
        return (slotDataVersion, slotDataSha256);
    }

    function launch() external outsideClaim onlyOwner beforeLaunch {
        uint256 sum = 0;
        for (uint256 i; i < 10; ++i) {
            sum += winnerSharesBps[i];
        }
        if (
            deadline <= block.timestamp || deadline - block.timestamp > MAX_DEADLINE_DELAY || judge == address(0)
                || _holdsOwnerRole(judge) || sum != 10_000 || settlementWindow == 0
                || settlementWindow > MAX_SETTLEMENT_WINDOW || !failureRuleConfigured || slotDataVersion == 0
                || slotDataSha256 == bytes32(0) || judgingPolicySha256 == bytes32(0)
        ) {
            revert InvalidConfiguration();
        }
        launched = true;
        emit Launched();
    }

    function _holdsOwnerRole(address account) private view returns (bool) {
        return account == owner || account == pendingOwner || account == feeBeneficiary;
    }

    function price(uint8 kind) public pure returns (uint256) {
        if (kind == 1) return 0.001 ether;
        if (kind == 2) return 0.002 ether;
        if (kind == 3) return 0.003 ether;
        if (kind == 4) return 0.005 ether;
        if (kind == 5) return 0.008 ether;
        if (kind == 6) return 0.012 ether;
        if (kind == 7) return 0.02 ether;
        revert InvalidKind();
    }

    function prices() external pure returns (uint256[7] memory values) {
        for (uint8 i = 1; i <= 7; ++i) {
            values[i - 1] = price(i);
        }
    }

    function buy(uint16 slot, uint8 kind, uint24 color, string calldata wish, address referrer)
        external
        payable
        outsideClaim
        duringSales
    {
        if (slot >= SLOT_COUNT) revert InvalidSlot();
        if (ornaments[slot].owner != address(0)) revert SlotTaken();
        if (msg.value != price(kind)) revert WrongPrice();
        if (bytes(wish).length > MAX_WISH_BYTES) revert WishTooLong();

        // Check eligibility before recording this purchase.
        bool valid = referrer != address(0) && referrer != msg.sender && ownedSlots[referrer].length != 0;
        uint256 gift = msg.value * 60 / 100;
        uint256 referral = msg.value * 25 / 100;
        if (valid) {
            _credit(referrer, referral);
        } else {
            gift += referral;
            referrer = address(0);
        }
        // Founder (10%) and operations (5%) share the immutable beneficiary.
        _credit(feeBeneficiary, msg.value * 15 / 100);
        treasury += gift;
        treasuryContribution[msg.sender] += gift;

        ornaments[slot] = Ornament(msg.sender, kind, color, slot, wish);
        ownedSlots[msg.sender].push(slot);
        soldSlots.push(slot);
        emit OrnamentBought(slot, msg.sender, kind, color, wish, referrer);
        if (bytes(wish).length != 0 && !hasWish[msg.sender]) _submitWish(msg.sender, wish);
    }

    function submitWish(string calldata wish) external outsideClaim duringSales {
        if (hasWish[msg.sender]) revert AlreadyEntered();
        if (bytes(wish).length == 0) revert EmptyWish();
        if (bytes(wish).length > MAX_WISH_BYTES) revert WishTooLong();
        _submitWish(msg.sender, wish);
    }

    function _submitWish(address author, string calldata wish) private {
        hasWish[author] = true;
        uint256 id = wishes.length;
        wishes.push(Wish(author, wish));
        emit WishSubmitted(id, author, wish);
    }

    function _credit(address account, uint256 amount) private {
        claimable[account] += amount;
        totalClaimable += amount;
    }

    function settlementEnd() public view returns (uint256) {
        return deadline + settlementWindow;
    }

    /// @notice The selected RefundBuyers policy refunds at the deadline on entry
    /// shortfall, from the judge's shortfall declaration, or at settlementEnd if at
    /// least ten entries exist and settlement failed.
    function refundsAvailable() public view returns (bool) {
        if (!launched || outcome == Outcome.Settled || block.timestamp < deadline) return false;
        return outcome == Outcome.Refunding || wishes.length < 10 || block.timestamp >= settlementEnd();
    }

    /// @notice The judge declares that fewer than ten recorded wishes qualify, instead of settling.
    /// Refunds open at once rather than at settlementEnd, and settlement is closed for good.
    /// Recorded wishes are free, so their count alone cannot show a shortfall.
    function declareShortfall() external outsideClaim {
        if (msg.sender != judge) revert Unauthorized();
        if (!launched || block.timestamp < deadline || outcome != Outcome.Pending) revert RefundUnavailable();
        outcome = Outcome.Refunding;
        emit ShortfallDeclared(msg.sender);
        emit RefundingStarted();
    }

    function settle(uint256[10] calldata wishIds) external outsideClaim {
        if (msg.sender != judge) revert Unauthorized();
        if (!launched || block.timestamp < deadline || outcome != Outcome.Pending || refundsAvailable()) {
            revert SettlementUnavailable();
        }
        uint256 lastPositive = 0;
        for (uint256 i; i < 10; ++i) {
            if (wishIds[i] >= wishes.length) revert InvalidWishId();
            for (uint256 j; j < i; ++j) {
                if (wishIds[i] == wishIds[j]) revert DuplicateWish();
            }
            if (winnerSharesBps[i] != 0) lastPositive = i;
        }

        outcome = Outcome.Settled;
        uint256 amount = treasury;
        treasury = 0;
        uint256 remaining = amount;
        for (uint256 i; i < 10; ++i) {
            uint256 payout = i == lastPositive ? remaining : amount * winnerSharesBps[i] / 10_000;
            remaining -= payout;
            _credit(wishes[wishIds[i]].author, payout);
        }
        emit Settled(wishIds, amount);
    }

    /// @notice Move the caller's original gift contributions into their pull balance.
    function refund() external outsideClaim {
        if (!refundsAvailable()) revert RefundUnavailable();
        uint256 amount = treasuryContribution[msg.sender];
        if (amount == 0) revert NothingToClaim();
        if (outcome != Outcome.Refunding) {
            outcome = Outcome.Refunding;
            emit RefundingStarted();
        }
        treasuryContribution[msg.sender] = 0;
        treasury -= amount;
        _credit(msg.sender, amount);
        emit RefundCredited(msg.sender, amount);
    }

    function claim() external outsideClaim {
        uint256 amount = claimable[msg.sender];
        if (amount == 0) revert NothingToClaim();
        claimable[msg.sender] = 0;
        totalClaimable -= amount;
        emit Claimed(msg.sender, amount);
        payingClaim = true;
        (bool success,) = payable(msg.sender).call{value: amount}("");
        payingClaim = false;
        if (!success) revert TransferFailed();
    }

    function ornamentCount() external view returns (uint256) {
        return soldSlots.length;
    }

    function wishCount() external view returns (uint256) {
        return wishes.length;
    }

    function slotsOf(address account) external view returns (uint16[] memory) {
        return ownedSlots[account];
    }

    function ornamentsPage(uint256 start, uint256 count) external view returns (Ornament[] memory page) {
        uint256 length = _pageLength(soldSlots.length, start, count);
        page = new Ornament[](length);
        for (uint256 i; i < length; ++i) {
            page[i] = ornaments[soldSlots[start + i]];
        }
    }

    function wishesPage(uint256 start, uint256 count) external view returns (Wish[] memory page) {
        uint256 length = _pageLength(wishes.length, start, count);
        page = new Wish[](length);
        for (uint256 i; i < length; ++i) {
            page[i] = wishes[start + i];
        }
    }

    function _pageLength(uint256 size, uint256 start, uint256 count) private pure returns (uint256) {
        if (start >= size) return 0;
        uint256 available = size - start;
        return count < available ? count : available;
    }
}
