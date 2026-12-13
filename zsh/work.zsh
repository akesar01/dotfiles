# Work/dev shell helpers. Sourced from ~/.zshrc
alias ccd='claude --dangerously-skip-permissions'

# Default JDK = 21 (project target; Mockito inline mocks break on JDK 26). Switch: export JAVA_HOME=$(/usr/libexec/java_home -v 26)
export JAVA_HOME="$(/usr/libexec/java_home -v 21)"
export PATH="$JAVA_HOME/bin:$PATH"
export PATH="/Applications/WezTerm.app/Contents/MacOS:$PATH"

# dev-workstation over SSM (no ssh key needed; auth = aws login). DEVK_VIA=ssh switches devk back to ssh.
export DEV_WS=i-02ece827953bed14e
_ssm() { aws ssm start-session --profile oolka-dev --region ap-south-1 --target $DEV_WS "$@"; }
# Run a shell script on dev-workstation as ubuntu, with a TTY.
_devws() {
  if [[ ${DEVK_VIA:-ssm} == ssh ]]; then ssh -t dev-workstation "$1"; return; fi
  local b64=$(printf '%s' "$1" | base64 | tr -d '\n')
  _ssm --document-name AWS-StartInteractiveCommand \
    --parameters "$(jq -cn --arg c "sudo -u ubuntu -H bash -lc \"\$(echo $b64 | base64 -d)\"" '{command:[$c]}')"
}
alias devlogin='aws login --profile oolka-dev'
# Shell as ubuntu (owns the kubeconfig); plain ssm-user has none.
devws() { _ssm --document-name AWS-StartInteractiveCommand --parameters '{"command":["sudo -iu ubuntu"]}'; }
# Dev Mongo on localhost:${1:-27019}; connect with ?directConnection=true
devmongo() { _ssm --document-name AWS-StartPortForwardingSessionToRemoteHost \
  --parameters host=dev.ai.mongo.internal,portNumber=27017,localPortNumber=${1:-27019}; }
# Any dev service through the internal gateway: devcurl /ms/s0/ready [curl args]
devcurl() { local p=$1; shift; curl -sS "$@" "https://ai.dev.oolka.in${p}"; echo; }

# devk — any dev EKS service via dev-workstation. `devk help` for usage.
devk() {
  local svc=$1 act=${2:-pods} pick=""
  if [[ -z $svc || $svc == help ]]; then
    cat <<'USAGE'
devk <service[-sN]> [action] [@deploy] [args]
  service   namespace minus the dev-<group>- prefix: ma-scheduler, ma-orchestrator-s1, loans-service, dps-s2
  actions   pods (default) | logs | sh | desc | events | env | restart-count | pf [localport] | k <kubectl args>
  @deploy   pick a deployment when the namespace has several: devk ma-orchestrator-s1 logs @subs
  devk ls [filter]   list dev namespaces
USAGE
    return
  fi
  if [[ $svc == ls ]]; then _devws "kubectl get ns -o name | sed 's#namespace/##' | grep '^dev-' | grep -- '${2:-}'"; return; fi
  shift; (( $# )) && shift
  [[ $1 == @* ]] && { pick=${1#@}; shift; }
  [[ $svc =~ ^[a-z0-9-]+$ && $pick =~ ^[a-z0-9-]*$ ]] || { echo "devk: bad service name"; return 1; }
  local pre="ns=\$(kubectl get ns -o name | sed 's#namespace/##' | grep -E '^dev-[a-z]+-$svc\$' | head -1)
[ -n \"\$ns\" ] || { echo \"devk: no namespace for $svc; try: devk ls $svc\" >&2; exit 1; }
dep=\$(kubectl -n \$ns get deploy -o name | sed 's#.*/##' | grep -- '$pick' | grep -x \"\$ns\" || kubectl -n \$ns get deploy -o name | sed 's#.*/##' | grep -- '$pick' | head -1)
k() { kubectl -n \$ns \"\$@\"; }"
  local cmd
  case $act in
    pods)   cmd='k get pods -o wide' ;;
    logs)   cmd="k logs -f --tail=${1:-200} deploy/\$dep" ;;
    sh)     cmd='k exec -it deploy/$dep -- sh' ;;
    desc)   cmd='k describe deploy/$dep' ;;
    events) cmd='k get events --sort-by=.lastTimestamp | tail -30' ;;
    env)    cmd="k exec deploy/\$dep -- env | sort | grep -viE 'pass|secret|token|key|uri'" ;;
    restart-count) cmd='k get pods -o custom-columns=POD:.metadata.name,RESTARTS:.status.containerStatuses[0].restartCount' ;;
    k)      cmd="k ${(j: :)${(q)@}}" ;;
    pf)
      local port
      if [[ ${DEVK_VIA:-ssm} == ssh ]]; then
        port=$(ssh dev-workstation "$pre
k get deploy/\$dep -o jsonpath='{.spec.template.spec.containers[0].ports[0].containerPort}'") || return 1
        local lport=${1:-$port}
        echo "devk: localhost:${lport} -> $svc pod :${port} (Ctrl-C to stop)"
        ssh -L "${lport}:localhost:${lport}" dev-workstation "$pre
k port-forward deploy/\$dep ${lport}:${port}"
        return
      fi
      # Pod IPs are not reachable from the workstation: kubectl port-forward there, then tunnel that port here.
      local rport=$((20000 + RANDOM % 10000)) log=$(mktemp)
      _devws "$pre
port=\$(k get deploy/\$dep -o jsonpath='{.spec.template.spec.containers[0].ports[0].containerPort}')
echo PFPORT \$port
timeout 8h kubectl -n \$ns port-forward deploy/\$dep $rport:\$port" < <(sleep 28800) > $log 2>&1 &
      local bg=$!
      for _ in {1..30}; do grep -q '^Forwarding from' <(tr -d '\r' < $log) && break; sleep 1; done
      port=$(tr -d '\r' < $log | awk '$1=="PFPORT"{print $2}')
      local sid=$(grep -o 'SessionId: [^ ]*' $log | head -1 | cut -d' ' -f2 | tr -d '.')
      if [[ -z $port ]]; then echo "devk: port-forward did not start:"; tr -d '\r' < $log | tail -5; kill $bg 2>/dev/null; rm -f $log; return 1; fi
      local lport=${1:-$port}
      echo "devk: localhost:${lport} -> $svc :${port} (Ctrl-C to stop)"
      _ssm --document-name AWS-StartPortForwardingSession --parameters portNumber=$rport,localPortNumber=$lport
      kill $bg 2>/dev/null
      [[ -n $sid ]] && aws ssm terminate-session --profile oolka-dev --region ap-south-1 --session-id $sid >/dev/null 2>&1
      rm -f $log
      return ;;
    *) echo "devk: unknown action '$act' (devk help)"; return 1 ;;
  esac
  _devws "$pre
$cmd"
}

# prod trace-store tunnel (SSM port-forward to :8095), see ~/.oolka/trace-tunnel.sh
alias trace-up='~/.oolka/trace-tunnel.sh start'
alias trace-status='~/.oolka/trace-tunnel.sh status'
alias trace-down='~/.oolka/trace-tunnel.sh stop'

# AWS prod (account 905847495333) via `aws login`; first run opens the browser and writes profile oolka-prod
export TRACE_AWS_PROFILE=oolka-prod
alias aws-prod-login='aws login --profile oolka-prod --region ap-south-1'
alias aws-prod-whoami='aws sts get-caller-identity --profile oolka-prod --region ap-south-1 --query "[Account,Arn]" --output text'
alias aws-dev-login='aws login --profile oolka-dev --region ap-south-1'
# SSM shell on a prod instance:  ssm-prod i-xxxxxxxx
ssm-prod() { aws ssm start-session --profile oolka-prod --region ap-south-1 --target "$1"; }
