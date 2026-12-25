package com.swapper.android

import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.StateRestorationTester
import androidx.compose.ui.test.junit4.createComposeRule
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test

class GuideFlowTest {
    @get:Rule val ui = createComposeRule()
    private var exits = 0

    @Test fun practiceSurvivesRecreationAndRequiresTheReceivingNetwork() {
        val state = StateRestorationTester(ui)
        state.setContent { MaterialTheme { SwapGuide(replay = false) { exits++ } } }
        ui.onNodeWithText("Connect").assertDoesNotExist()
        ui.onNodeWithText("Try a practice swap").performScrollTo().performClick()
        ui.onNodeWithText("0.1").performScrollTo().performClick()
        ui.onNodeWithText("150 USDC").assertExists()
        ui.onNodeWithText("Check the network").performClick()
        ui.onNodeWithText("Ethereum").performScrollTo().performClick()
        ui.onNodeWithText("Continue").assertIsNotEnabled()
        state.emulateSavedInstanceStateRestore()
        ui.onNodeWithText("Ethereum").assertIsSelected()
        ui.onNodeWithText("Continue").assertIsNotEnabled()
        ui.onNodeWithContentDescription("Back").performClick()
        ui.onNodeWithText("0.1").assertIsSelected()
        ui.onNodeWithText("Check the network").performClick()
        ui.onNodeWithText("Base").performScrollTo().performClick()
        ui.onNodeWithText("Continue").performClick()
        ui.onNodeWithText("Send only once").assertExists()
        ui.onNodeWithText("Create order").assertDoesNotExist()
        ui.runOnIdle { assertEquals(0, exits) }
        ui.onNodeWithText("Explore live quotes").performClick()
        ui.runOnIdle { assertEquals(1, exits) }
    }

    @Test fun welcomeIsImmediatelySkippable() {
        ui.mainClock.autoAdvance = false
        ui.setContent { MaterialTheme { SwapGuide(replay = false) { exits++ } } }
        ui.onNodeWithText("Skip intro").assertIsEnabled().performClick()
        ui.runOnIdle { assertEquals(1, exits) }
    }

    @Test fun replayExitsWithoutOpeningQuotes() {
        ui.setContent { MaterialTheme { SwapGuide(replay = true) { exits++ } } }
        ui.onNodeWithText("Try a practice swap").performScrollTo().performClick()
        ui.onNodeWithText("Close").performClick()
        ui.runOnIdle { assertEquals(1, exits) }
    }
}
