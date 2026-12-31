# Azure resource group access

A script that gives one person access to a single new resource group in your Azure subscription, and nothing else in it. What they create there is billed to your subscription, using its credits first.

## Run it

1. Open [Azure Cloud Shell](https://shell.azure.com), sign in and choose **Bash**. If it asks about storage, "No storage account required" is fine.
2. Paste this and press Enter:

   ```bash
   curl -fsSLO https://raw.githubusercontent.com/AbhinavTrips/azure-resource-group-access/main/grant-access.sh && bash grant-access.sh
   ```

3. Enter your subscription ID, a name for the new resource group, the person's email and, if you want one, a monthly budget.
4. Check the summary and type `yes`. Nothing changes before that.
5. Send the person the text printed at the end. It has their sign-in details and, if they were invited, their invitation link.

If it stops midway, fix the problem it describes and run it again.

## What you need

- **Owner** on the subscription, or **Contributor** plus **User Access Administrator**.
- Permission to invite guests to your Microsoft Entra directory. In a company directory, an admin may need to do this.

## What it does

- Invites the person to your directory as a guest, if they aren't in it yet.
- Creates the resource group, in East US 2 unless you choose another region.
- Gives them the **Contributor** role on that resource group only. They can create, change and delete resources in it, but can't give anyone else access.
- Sets a monthly budget for the resource group, if you enter one. See [Budget](#budget).
- Registers common Azure services (resource providers) on the subscription. This is free, and they can't do it themselves with access to only one group.

## Before you run it

- **Azure can't cap spending on a resource group.** Agree on an amount with the person, even if you set a budget.
- Once credits run out you may be charged, depending on your subscription type. Credits often don't cover Marketplace items.
- Check that your credits' terms allow someone else to use them.

## Budget

The amount is in your subscription's billing currency and resets on the 1st of each month. You and the person both get an email when spending on the resource group reaches 50%, 80% and 100% of it, and when it's forecast to reach 100%.

- **It doesn't stop spending.** Resources keep running and costing money after the budget is passed.
- **Warnings are delayed.** Azure's cost data is usually 8 to 24 hours old, and budgets are checked about once a day.
- The budget is on your subscription, so the person can't change or delete it.
- If the budget can't be set, the script stops before giving access. Azure Sponsorship, Azure for Students and some partner (CSP) subscriptions don't support budgets, and new subscriptions can take up to 48 hours.
- To change the amount, run the script again with the same resource group, or edit it in the portal under your subscription's **Budgets**.

## Skip the questions

```bash
bash grant-access.sh --subscription <id or name> --resource-group <name> --email person@example.com --location eastus2 --budget 100 --alert-email you@example.com
```

Use `--budget none` for no budget. You still have to type `yes` to confirm.

## Undo it

- **Remove their access:** in the Azure portal, open the resource group, then **Access control (IAM) > Role assignments**, and remove them.
- **Delete the resource group and everything in it** (this can't be undone):

  ```bash
  az group delete --name <name> --subscription <id>
  ```

- **Remove the budget:** in the portal, open your subscription, then **Budgets**. Deleting the resource group doesn't delete it.

Removing access or deleting the group doesn't remove the guest account. To do that, delete the user in Microsoft Entra ID.
