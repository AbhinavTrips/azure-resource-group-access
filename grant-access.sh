#!/usr/bin/env bash
#
# Gives one person access to ONE new resource group in your Azure subscription.
#
# Easiest way to run it (nothing to install):
#   1. Open https://shell.azure.com, sign in and choose Bash.
#   2. Upload this file (Manage files > Upload).
#   3. Run:  bash grant-access.sh
#
# It asks for your subscription, a resource group name and the person's email, shows
# a summary, and changes nothing until you type "yes". It is safe to run again if it stops midway.
#
# You need: Owner (or Contributor + User Access Administrator) on the subscription,
# and permission to invite guests to your Microsoft Entra directory.
#
# To skip the questions:
#   bash grant-access.sh --subscription <id or name> --resource-group <name> \
#                        [--location eastus2] [--email person@example.com]
#
# To undo it later:
#   Remove access only:  Azure portal > the resource group > Access control (IAM)
#   Remove everything:   az group delete --name <name> --subscription <id>

set -euo pipefail

EMAIL=""
SUBSCRIPTION=""
GROUP=""
LOCATION="eastus2"                    # default region; change with --location
ROLE_NAME="Contributor"               # create/manage resources; cannot grant access to others
ROLE_ID="b24988ac-6180-42a0-ab88-20f7382dd24c"

# Services must be switched on for the whole subscription before anyone can use them,
# and someone limited to one resource group cannot do that. Switching them on is free.
PROVIDERS="Microsoft.Compute Microsoft.Network Microsoft.Storage Microsoft.Web
Microsoft.App Microsoft.ContainerRegistry Microsoft.ContainerInstance
Microsoft.ContainerService Microsoft.KeyVault Microsoft.ManagedIdentity
Microsoft.Sql Microsoft.DBforPostgreSQL Microsoft.DocumentDB Microsoft.Cache
Microsoft.CognitiveServices Microsoft.MachineLearningServices Microsoft.Search
Microsoft.OperationalInsights Microsoft.Insights Microsoft.ServiceBus Microsoft.EventHub"

die() { echo; echo "STOPPED: $*" >&2; exit 1; }
step() { echo; echo "==> $*"; }

while [ $# -gt 0 ]; do
  case "$1" in
    --subscription|--resource-group|--location|--email)
      [ $# -ge 2 ] || die "$1 needs a value."
      case "$1" in
        --subscription) SUBSCRIPTION="$2" ;;
        --resource-group) GROUP="$2" ;;
        --location) LOCATION="$2" ;;
        --email) EMAIL="$2" ;;
      esac
      shift 2 ;;
    -h|--help) sed -n '2,/^$/s/^# \{0,1\}//p' "$0"; exit 0 ;;
    *) die "Unknown option: $1" ;;
  esac
done

# ---------- Sign in and collect details ----------

command -v az >/dev/null 2>&1 || die "Azure CLI not found. Run this at https://shell.azure.com instead."
if ! ORIGINAL_SUB=$(az account show --query id -o tsv 2>/dev/null); then
  step "Signing you in to Azure"
  az login -o none
  ORIGINAL_SUB=$(az account show --query id -o tsv)
fi

if [ -z "$SUBSCRIPTION" ]; then
  echo; echo "Your subscriptions:"
  az account list --query "[].{Name:name, ID:id, State:state}" -o table
  echo
  read -r -p "Subscription ID (or name) to share: " SUBSCRIPTION
fi
if [ -z "$GROUP" ]; then
  read -r -p "New resource group name: " GROUP
fi
if [ -z "$EMAIL" ]; then
  read -r -p "Email of the person to give access to: " EMAIL
fi

[ -n "$SUBSCRIPTION" ] || die "No subscription given."
[[ "$GROUP" =~ ^[A-Za-z0-9._\(\)-]{1,90}$ && "$GROUP" != *. ]] \
  || die "Invalid resource group name. Use letters, numbers, - _ . ( ), and don't end with a dot."
[[ "$EMAIL" =~ ^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+$ ]] || die "Invalid or missing email: '$EMAIL'"

SUB_ID=$(az account show --subscription "$SUBSCRIPTION" --query id -o tsv) \
  || die "Can't find subscription '$SUBSCRIPTION'. If it's in another account, run 'az login' and try again."
SUB_NAME=$(az account show --subscription "$SUB_ID" --query name -o tsv)
TENANT_ID=$(az account show --subscription "$SUB_ID" --query tenantId -o tsv)
ME=$(az account show --subscription "$SUB_ID" --query user.name -o tsv)

# Work in the chosen subscription's directory, then put your default back on exit.
trap 'az account set --subscription "$ORIGINAL_SUB" >/dev/null 2>&1 || true' EXIT
az account set --subscription "$SUB_ID"

NOTE="new"
if [ "$(az group exists --name "$GROUP" --subscription "$SUB_ID")" = "true" ]; then
  COUNT=$(az resource list --resource-group "$GROUP" --subscription "$SUB_ID" --query "length(@)" -o tsv)
  NOTE="ALREADY EXISTS with $COUNT resource(s), which this person will be able to change or delete"
  LOCATION=$(az group show --name "$GROUP" --subscription "$SUB_ID" --query location -o tsv)
fi

cat <<SUMMARY

----------------------------------------------------------------
  Signed in as:    $ME
  Subscription:    $SUB_NAME ($SUB_ID)
  Resource group:  $GROUP - $NOTE
  Region:          $LOCATION
  Person:          $EMAIL
  Access:          $ROLE_NAME on this resource group only

  This will:
    - invite them as a guest in your directory, if they aren't in it yet
    - create the resource group and give them access to it
    - switch on common Azure services for the subscription (free)

  Whatever they create is billed to this subscription, using its
  credits first. This script does not set a spending limit.
----------------------------------------------------------------
SUMMARY
read -r -p 'Type "yes" to continue: ' ANSWER
[ "$ANSWER" = "yes" ] || die "Nothing was changed."

# ---------- Make the changes ----------

step "Finding $EMAIL in your directory"
USER_INFO=$(az rest --method GET --url 'https://graph.microsoft.com/v1.0/users' \
  --url-parameters "\$filter=mail eq '$EMAIL' or userPrincipalName eq '$EMAIL'" \
                   '$select=id,externalUserState' \
  --query "value[0].[id, externalUserState]" -o tsv) \
  || die "Couldn't search your directory (see the error above)."
USER_ID=$(printf '%s\n' "$USER_INFO" | sed -n 1p | cut -f1)
USER_STATE=$(printf '%s\n' "$USER_INFO" | tr '\t' '\n' | sed -n 2p)
[ "$USER_ID" != "None" ] || USER_ID=""

INVITE_URL=""
if [ -z "$USER_ID" ] || [ "$USER_STATE" = "PendingAcceptance" ]; then
  step "Sending a guest invitation"
  INVITE=$(az rest --method POST --url 'https://graph.microsoft.com/v1.0/invitations' \
    --headers 'Content-Type=application/json' \
    --body "{\"invitedUserEmailAddress\":\"$EMAIL\",\"inviteRedirectUrl\":\"https://portal.azure.com/$TENANT_ID\",\"sendInvitationMessage\":true}" \
    --query "[invitedUser.id, inviteRedeemUrl]" -o tsv) \
    || die "Couldn't invite $EMAIL. Your directory may only let admins invite guests; ask an admin to invite them, then run this again."
  USER_ID=$(printf '%s\n' "$INVITE" | tr '\t' '\n' | sed -n 1p)
  INVITE_URL=$(printf '%s\n' "$INVITE" | tr '\t' '\n' | sed -n 2p)
else
  echo "Already there."
fi
[ -n "$USER_ID" ] || die "Azure didn't return an ID for $EMAIL."

if [ "$NOTE" = "new" ]; then
  step "Creating resource group $GROUP"
  az group create --name "$GROUP" --location "$LOCATION" --subscription "$SUB_ID" -o none \
    || die "Couldn't create the resource group (see the error above)."
fi

step "Giving $ROLE_NAME access to $GROUP"
SCOPE="/subscriptions/$SUB_ID/resourceGroups/$GROUP"
TRY=1
# A brand-new guest can take a minute to become visible to Azure, so retry that case only.
until ERR=$(az role assignment create --assignee-object-id "$USER_ID" \
    --assignee-principal-type User --role "$ROLE_ID" --scope "$SCOPE" \
    --subscription "$SUB_ID" -o none 2>&1); do
  case "$ERR" in
    *RoleAssignmentExists*|*"already exists"*) break ;;
    *PrincipalNotFound*|*"does not exist in the directory"*)
      [ "$TRY" -lt 10 ] || die "$ERR"
      echo "Waiting for the new guest account to be ready..."
      TRY=$((TRY + 1)); sleep 10 ;;
    *) echo "$ERR" >&2
       die "Couldn't give access. You need Owner or User Access Administrator on the subscription." ;;
  esac
done

step "Switching on common Azure services"
FAILED=""
for P in $PROVIDERS; do
  az provider register --namespace "$P" --subscription "$SUB_ID" -o none 2>/dev/null || FAILED="$FAILED $P"
done
[ -z "$FAILED" ] && echo "Requested. They finish in the background within a few minutes." \
  || echo "Couldn't switch on:$FAILED (you can do this later in the portal)."

step "Checking what they can access"
SCOPES=$(az role assignment list --all --subscription "$SUB_ID" \
  --query "[?principalId=='$USER_ID'].[roleDefinitionName, scope]" -o tsv) \
  || die "Access was requested but couldn't be checked. See the resource group's Access control (IAM) page."
printf '%s\n' "$SCOPES"
printf '%s\n' "$SCOPES" | cut -f2 | grep -Fqix "$SCOPE" \
  || die "The new access isn't showing yet. Wait a minute and run this again."
if printf '%s\n' "$SCOPES" | cut -f2 | grep -Fqivx "$SCOPE"; then
  echo "NOTE: this person also had other access in this subscription, listed above."
fi

cat <<DONE

================================================================
DONE. Send everything below to $EMAIL:

  Subscription:    $SUB_NAME ($SUB_ID)
  Resource group:  $GROUP ($LOCATION)
DONE
[ -z "$INVITE_URL" ] || printf '\n  First, accept the invitation (also emailed to you):\n  %s\n' "$INVITE_URL"
cat <<DONE

  Portal:   https://portal.azure.com/$TENANT_ID
  Terminal: az login --tenant $TENANT_ID
            az account set --subscription $SUB_ID
================================================================
DONE
