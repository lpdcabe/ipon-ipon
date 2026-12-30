# IPON Discord setup

## Dashboard and celebrations

Run [021](supabase/migrations/202612300021_discord_dashboard.sql) after 020. Register all 13 commands using the script below. Use /help for the guide, /status for this week's tickets, /profile for your own details and /dashboard for interactive controls.

The linked IPON admin can choose **Publish to this channel** on the private dashboard and pin the resulting board. Choose a channel whose members may see the group totals. Members can use Refresh and request private details. The board asks for confirmation before drawing or spending a reroll. Choosing a swap partner sends the offer immediately.

For automatic updates after website and Discord actions, set DISCORD_BOT_TOKEN as a sensitive server-only Vercel Production variable and redeploy. Install the bot in the server and give it access to the selected channel. Only the newest published board receives automatic edits. Without this optional setting, Refresh still works.

Countdown alerts use the reminders webhook within 30 minutes of each scheduled opening. Perfect Week celebrates all active members paying the same week, including late payments. The achievements webhook also receives group milestones and Monthly MVP at 9 AM Manila on the first day of each month. MVP counts tickets paid before deadlines falling in the previous month. Ties share the award. Installation sends no catch-up posts. The next payment checks unannounced group milestones.

## Reports, badges and swaps

1. Create the 🔄・swap-requests text channel in VIETNAM. Under Edit Channel → Integrations → Webhooks, create a webhook. Save its URL privately in Supabase Vault as `ipon_discord_swaps`. No admin permissions are needed for the bot.
2. Sunday reports use the savings webhook by default. To use a dedicated channel, add its webhook to Vault as `ipon_discord_weekly`. Check that the existing group code and achievements webhook are configured.
3. In the Supabase SQL Editor run all of [019](supabase/migrations/202612300019_community.sql) after 014 and Discord setup. This replaces 018 even if 018 failed. **Installation queues previously earned, unannounced badges for active members.** Keep 019 installed after any earlier migrations that replace ipon_action.
4. Check the member count and swap hook flag returned by the migration. The Sunday job runs at 12:00 UTC (8 PM Manila). Each scheduled raffle week gets one report. Weekly collected and outstanding amounts cover that week's tickets. Progress uses all confirmed savings for active members against ₱27,560 per member. A paused raffle skips the report. Approved swaps still appear in raffle results as well.

On Fire requires four consecutive on-time payments. Perfect Month covers every scheduled draw in one Manila calendar month, including a partial first or final month. Payments must be recorded before the next scheduled opening. Speed Saver counts the first ten minutes after drawing, including the ten-minute mark. Setting money aside alone does not count as payment.

## Slash commands

1. Run [020](supabase/migrations/202612300020_discord_commands.sql) in Supabase after 019. In IPON → Admin → Trip & members, verify every linked Discord user ID. A linked user can draw, reroll and offer swaps for that member.
2. Create an IPON application in the [Discord Developer Portal](https://discord.com/developers/applications). Install it in VIETNAM using Guild Install with the applications.commands scope. If adding the bot scope, leave administrator permission off. No gateway or privileged intents are needed.
3. From General Information copy the application ID and public key. Enable Discord Developer Mode and right-click VIETNAM → Copy Server ID for the guild ID.
4. Set these server environment variables in Vercel Production, then redeploy. Keep the Supabase key private and out of client code.

   | Variable | Source |
   | --- | --- |
   | DISCORD_APPLICATION_ID | Discord application ID |
   | DISCORD_PUBLIC_KEY | Discord application public key |
   | DISCORD_GUILD_ID | VIETNAM server ID |
   | SUPABASE_SERVICE_ROLE_KEY | Supabase server-only service role key |

5. In General Information set Interactions Endpoint URL to `https://ipon-system-seven.vercel.app/api/discord`. Save and wait for Discord to validate it.
6. In a local ignored `.env.discord` file set DISCORD_APPLICATION_ID, DISCORD_GUILD_ID and DISCORD_BOT_TOKEN (from the Bot tab). Run `node --env-file=.env.discord register-discord.js` from the project root. Registration updates only the 13 named commands.
7. Check /balance and /group with a linked account. Replies are private. /unpaid lists outstanding amounts, /leaderboard ranks savings, /countdown reads the trip date and /pay opens Pay Here. **/draw and /reroll week perform real draws immediately.** /swap week member sends a request for the same week. The other member accepts or declines inside IPON. Normal group notifications still apply.

See Discord's [interaction documentation](https://docs.discord.com/developers/interactions/receiving-and-responding) and [command registration guide](https://docs.discord.com/developers/interactions/application-commands).
