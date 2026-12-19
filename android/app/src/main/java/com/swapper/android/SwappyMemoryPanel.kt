package com.swapper.android

import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp

@Composable
internal fun MemoryPanel(original: SwappyMemory?, close: () -> Unit, save: (SwappyMemory?) -> Unit) {
    var draft by remember(original) { mutableStateOf(original ?: SwappyMemory()) }
    var confirm by remember { mutableStateOf(false) }
    ReplyHeading("Swappy Memory", if (original == null) "Off" else "On device", R.drawable.swappyhello)
    Text("Save your markets, briefing style and completed practice checks on this device. No prompts, addresses, balances or trading permissions.")
    Title("Favorite markets", 19)
    PulseQuery.supported.chunked(3).forEach { row ->
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            row.forEach { asset ->
                val picked = asset in draft.favorites
                Column(Modifier.weight(1f).sticker(if (picked) Gold else Color.White, 16, 2)
                    .toggleable(picked, role = Role.Checkbox) { on ->
                        draft = draft.copy(favorites = if (on) draft.favorites + asset else draft.favorites - asset)
                    }.padding(vertical = 10.dp), horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(5.dp)) {
                    Image(painterResource(asset.icon), null, Modifier.size(28.dp))
                    Title(asset.ticker, 15)
                }
            }
        }
    }
    Text(if (draft.valid) draft.favorites.joinToString(" / ") { it.ticker } else "Choose at least one market.",
        color = if (draft.valid) Muted else Red)
    Title("Briefing style", 19)
    CoachChoices(listOf("Guided", "Quick"), if (draft.guided) 0 else 1) { draft = draft.copy(guided = it == 0) }
    Text(if (draft.guided) "Include a short lesson on risk." else "Focus on the numbers and headlines.")
    Text("${draft.learned.size} of 3 practice checks complete", Modifier.fillMaxWidth().sticker(Mint).padding(14.dp))
    Action(if (original == null) "Enable memory" else "Save changes", enabled = draft.valid) { save(draft) }
    TextButton(onClick = close, modifier = Modifier.fillMaxWidth()) { Title("Cancel", 17) }
    if (original != null) TextButton(onClick = { confirm = true }, modifier = Modifier.fillMaxWidth()) {
        Text("Turn off and erase memory", color = Red)
    }
    if (confirm) AlertDialog(onDismissRequest = { confirm = false }, title = { Title("Erase memory?", 21) },
        text = { Text("Forget preferences and practice progress. Your boards and paper trades will stay.") },
        confirmButton = { TextButton(onClick = { save(null) }) { Text("Erase memory") } },
        dismissButton = { TextButton(onClick = { confirm = false }) { Text("Cancel") } })
}
