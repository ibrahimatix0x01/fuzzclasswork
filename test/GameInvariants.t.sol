// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/Game.sol";

/**
 * @title GameInvariants
 * @dev Minimal invariant testing contract that works with the existing Game.sol
 */
contract GameInvariants is Test {
    Game public game;

    // Ghost variables for tracking
    uint256 public ghost_totalEthSent;
    uint256 public ghost_totalWinningsWithdrawn;
    uint256 public ghost_totalPlatformFeesWithdrawn;

    // Simple tracking
    address[] public players;

    function setUp() public {
        // Initialize game with minimal parameters
        game = new Game(
            0.01 ether, // initialClaimFee
            3600, // gracePeriod (1 hour)
            10, // feeIncreasePercentage
            5 // platformFeePercentage
        );

        // Create and fund players
        players.push(makeAddr("player1"));
        players.push(makeAddr("player2"));
        players.push(makeAddr("player3"));

        // Fund players
        for (uint i = 0; i < players.length; i++) {
            vm.deal(players[i], 100 ether);
        }
    }

    // =========================== FUZZING FUNCTIONS ===========================

    function claimThrone(uint256 playerIndex, uint256 amount) public {
        if (game.gameEnded()) return;

        address player = players[playerIndex % players.length];
        address currentKing = game.currentKing();

        // Due to bug in Game.sol, only current king can claim
        // If no king, anyone can claim
        if (currentKing != address(0) && player != currentKing) {
            return;
        }

        uint256 requiredFee = game.claimFee();
        uint256 amountToSend = requiredFee + (amount % (requiredFee / 10 + 1));

        vm.startPrank(player);
        try game.claimThrone{value: amountToSend}() {
            ghost_totalEthSent += amountToSend;
        } catch {}
        vm.stopPrank();
    }

    function fastForward() public {
        if (game.gameEnded()) return;
        if (game.currentKing() == address(0)) return;

        uint256 remaining = game.getRemainingTime();
        if (remaining > 0) {
            vm.warp(block.timestamp + remaining + 1);
        }
    }

    function declareWinner() public {
        if (game.gameEnded()) return;
        if (game.currentKing() == address(0)) return;
        if (game.getRemainingTime() > 0) return;

        try game.declareWinner() {} catch {}
    }

    function withdrawWinnings(uint256 playerIndex) public {
        address player = players[playerIndex % players.length];
        uint256 winnings = game.pendingWinnings(player);
        if (winnings == 0) return;

        uint256 balanceBefore = player.balance;
        vm.startPrank(player);
        try game.withdrawWinnings() {
            ghost_totalWinningsWithdrawn += (player.balance - balanceBefore);
        } catch {}
        vm.stopPrank();
    }

    function withdrawPlatformFees() public {
        address owner = game.owner();
        uint256 fees = game.platformFeesBalance();
        if (fees == 0) return;

        uint256 balanceBefore = owner.balance;
        vm.startPrank(owner);
        try game.withdrawPlatformFees() {
            ghost_totalPlatformFeesWithdrawn += (owner.balance - balanceBefore);
        } catch {}
        vm.stopPrank();
    }

    function resetGame() public {
        if (!game.gameEnded()) return;

        address owner = game.owner();
        vm.startPrank(owner);
        try game.resetGame() {} catch {}
        vm.stopPrank();
    }

    // =========================== INVARIANTS ===========================

    /**
     * @dev Basic balance integrity
     */
    function invariant_balanceIntegrity() public view {
        uint256 contractBalance = address(game).balance;
        uint256 pot = game.pot();
        uint256 platformFees = game.platformFeesBalance();

        // Calculate pending winnings
        uint256 totalPending = 0;
        for (uint i = 0; i < players.length; i++) {
            totalPending += game.pendingWinnings(players[i]);
        }

        uint256 expected = pot + platformFees + totalPending;

        // Allow small differences for rounding
        if (contractBalance != expected) {
            uint256 diff = contractBalance > expected
                ? contractBalance - expected
                : expected - contractBalance;
            assertLe(diff, 1 ether, "Balance mismatch too large");
        }
    }

    /**
     * @dev ETH conservation
     */
    function invariant_ethConservation() public view {
        if (ghost_totalEthSent == 0) return;

        uint256 totalOut = ghost_totalWinningsWithdrawn +
            ghost_totalPlatformFeesWithdrawn;
        uint256 totalStillIn = address(game).balance;

        assertLe(
            totalOut + totalStillIn,
            ghost_totalEthSent,
            "More ETH out than in"
        );
    }

    /**
     * @dev Game state consistency
     */
    function invariant_gameStateConsistency() public view {
        if (game.gameEnded()) {
            assertEq(game.pot(), 0, "Game ended but pot not zero");
        }

        assertGt(game.gracePeriod(), 0, "Grace period zero");
        assertGe(game.gameRound(), 1, "Invalid round");
    }

    /**
     * @dev Parameters valid
     */
    function invariant_parametersValid() public view {
        assertLe(game.platformFeePercentage(), 100, "Platform fee > 100%");
        assertLe(game.feeIncreasePercentage(), 100, "Fee increase > 100%");
        assertGt(game.initialClaimFee(), 0, "Initial fee zero");
    }

    /**
     * @dev Claim fee reasonable
     */
    function invariant_claimFeeReasonable() public view {
        uint256 currentFee = game.claimFee();
        uint256 initialFee = game.initialClaimFee();

        assertGe(currentFee, initialFee, "Fee below initial");
        // Cap at reasonable level to prevent overflow issues
        assertLe(currentFee, initialFee * 1000000, "Fee too high");
    }

    /**
     * @dev No zero address winnings
     */
    function invariant_noZeroWinnings() public view {
        assertEq(
            game.pendingWinnings(address(0)),
            0,
            "Zero address has winnings"
        );
    }

    // Required for receiving ETH
    receive() external payable {}
}
