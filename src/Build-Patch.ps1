param(
    [Parameter(Mandatory)][string]$InputDll,
    [Parameter(Mandatory)][string]$OutputDll,
    [Parameter(Mandatory)][string]$SettingsDirectory,
    [Parameter(Mandatory)][string]$DnlibPath
)
$ErrorActionPreference = 'Stop'
Add-Type -Path $DnlibPath
$module = [dnlib.DotNet.ModuleDefMD]::Load($InputDll)
if ($module.IsStrongNameSigned -or $module.Assembly.HasPublicKey) { throw 'Unexpected signed assembly.' }
$service = $module.GetTypes() | Where-Object FullName -eq 'SoundStage.Services.SonarDevices.SonarDeviceService'
$lambdaType = $service.NestedTypes | Where-Object { [string]$_.Name -eq '<>c' }
$defaultPredicate = $lambdaType.Methods | Where-Object { $_.Name -like '<DefaultClassicDevices>*' }
$validationPredicate = $lambdaType.Methods | Where-Object { $_.Name -like '<AreEndpointsConfigured>*' }
$factory = ($module.GetTypes() | Where-Object { $_.FullName -like '*.ConfigurationValidatorFactory' }).Methods | Where-Object { $_.Name -eq 'Create' }
$validator = ($module.GetTypes() | Where-Object { $_.FullName -like '*.GameValidator' }).Methods | Where-Object { $_.Name -eq 'IsValid' }
$constructor = $service.FindStaticConstructor()
if (@($defaultPredicate).Count -ne 1 -or @($validationPredicate).Count -ne 1 -or !$factory -or !$validator -or !$constructor) { throw 'Unexpected Sonar assembly layout.' }
$op = [dnlib.DotNet.Emit.OpCodes]
$instruction = [dnlib.DotNet.Emit.Instruction]
$fileType = $module.GetTypeRefs() | Where-Object FullName -eq 'System.IO.File' | Select-Object -First 1
$roleGetter = $defaultPredicate.Body.Instructions[1].Operand
if ($roleGetter.Name -ne 'get_Role') { throw 'Unexpected default selector.' }
$fileExists = [dnlib.DotNet.MemberRefUser]::new($module,'Exists',[dnlib.DotNet.MethodSig]::CreateStatic($module.CorLibTypes.Boolean,$module.CorLibTypes.String),$fileType)
$preferred = [dnlib.DotNet.MethodDefUser]::new('GetPreferredWindowsPlaybackRole',[dnlib.DotNet.MethodSig]::CreateStatic($roleGetter.MethodSig.RetType))
$preferred.Attributes = [dnlib.DotNet.MethodAttributes]'Assembly, Static, HideBySig'
$preferred.Body = [dnlib.DotNet.Emit.CilBody]::new()
$readAllText = [dnlib.DotNet.MemberRefUser]::new($module,'ReadAllText',[dnlib.DotNet.MethodSig]::CreateStatic($module.CorLibTypes.String,$module.CorLibTypes.String),$fileType)
$stringEquals = [dnlib.DotNet.MemberRefUser]::new($module,'op_Equality',[dnlib.DotNet.MethodSig]::CreateStatic($module.CorLibTypes.Boolean,$module.CorLibTypes.String,$module.CorLibTypes.String),$module.CorLibTypes.String.TypeDefOrRef)
$preferred.Body.InitLocals = $true
$storedName = [dnlib.DotNet.Emit.Local]::new($module.CorLibTypes.String)
$selectedRole = [dnlib.DotNet.Emit.Local]::new($roleGetter.MethodSig.RetType)
[void]$preferred.Body.Variables.Add($storedName)
[void]$preferred.Body.Variables.Add($selectedRole)
$fallback = $instruction::Create($op::Ldstr,(Join-Path $SettingsDirectory 'use-media.flag'))
$tryStart = $instruction::Create($op::Ldstr,(Join-Path $SettingsDirectory 'playback-output.txt'))
$catchIO = $instruction::Create($op::Pop)
$catchAccess = $instruction::Create($op::Pop)
$done = $instruction::Create($op::Ldloc_1)
$nil = $instruction::Create($op::Leave_S,$fallback)
$game = $instruction::Create($op::Ldc_I4_2)
$preferenceBody = $preferred.Body.Instructions
$preferenceBody.Add($tryStart)
$preferenceBody.Add($instruction::Create($op::Call,[dnlib.DotNet.IMethod]$readAllText))
$preferenceBody.Add($instruction::Create($op::Stloc_0))
foreach ($entry in @(
    @{Name='Chat'; Role=$op::Ldc_I4_1}, @{Name='Gaming'; Role=$op::Ldc_I4_2},
    @{Name='Media'; Role=$op::Ldc_I4_5}, @{Name='Aux'; Role=$op::Ldc_I4_6}
)) {
    $next = $instruction::Create($op::Nop)
    $preferenceBody.Add($instruction::Create($op::Ldloc_0))
    $preferenceBody.Add($instruction::Create($op::Ldstr,$entry.Name))
    $preferenceBody.Add($instruction::Create($op::Call,[dnlib.DotNet.IMethod]$stringEquals))
    $preferenceBody.Add($instruction::Create($op::Brfalse_S,$next))
    $preferenceBody.Add($instruction::Create($entry.Role))
    $preferenceBody.Add($instruction::Create($op::Stloc_1))
    $preferenceBody.Add($instruction::Create($op::Leave_S,$done))
    $preferenceBody.Add($next)
}
foreach ($item in @(
    $nil, $catchIO, $instruction::Create($op::Leave_S,$fallback), $catchAccess, $instruction::Create($op::Leave_S,$fallback),
    $done, $instruction::Create($op::Ret),
    $fallback, $instruction::Create($op::Call,[dnlib.DotNet.IMethod]$fileExists),
    $instruction::Create($op::Brfalse_S,$game), $instruction::Create($op::Ldc_I4_5),
    $instruction::Create($op::Ret), $game, $instruction::Create($op::Ret)
)) { $preferenceBody.Add($item) }
foreach ($catch in @(
    @{Namespace='System.IO'; Name='IOException'; Start=$catchIO; End=$catchAccess},
    @{Namespace='System'; Name='UnauthorizedAccessException'; Start=$catchAccess; End=$done}
)) {
    $handler = [dnlib.DotNet.Emit.ExceptionHandler]::new([dnlib.DotNet.Emit.ExceptionHandlerType]::Catch)
    $handler.TryStart = $tryStart
    $handler.TryEnd = $catchIO
    $handler.HandlerStart = $catch.Start
    $handler.HandlerEnd = $catch.End
    $handler.CatchType = [dnlib.DotNet.TypeRefUser]::new($module,$catch.Namespace,$catch.Name,$fileType.ResolutionScope)
    $preferred.Body.ExceptionHandlers.Add($handler)
}
$service.Methods.Add($preferred)
function Replace-GameConstant($method) {
    $constant = @($method.Body.Instructions | Where-Object { $_.OpCode.Code -eq 'Ldc_I4_2' })
    if ($constant.Count -ne 1) { throw "Unexpected Gaming constant in $($method.Name)." }
    $constant[0].OpCode = $op::Call
    $constant[0].Operand = $preferred
}
Replace-GameConstant $defaultPredicate
Replace-GameConstant $validator
# Keep activation lists intact and validate the chosen playback channel, Chat and Mic.
$validationPredicate.Body.Instructions.Clear()
$valid = $instruction::Create($op::Ldc_I4_1)
foreach ($item in @(
    $instruction::Create($op::Ldarg_1),
    $instruction::Create($op::Callvirt,[dnlib.DotNet.IMethod]$roleGetter),
    $instruction::Create($op::Call,[dnlib.DotNet.IMethod]$preferred),
    $instruction::Create($op::Beq_S,$valid),
    $instruction::Create($op::Ldarg_1),
    $instruction::Create($op::Callvirt,[dnlib.DotNet.IMethod]$roleGetter),
    $instruction::Create($op::Ldc_I4_1),
    $instruction::Create($op::Beq_S,$valid),
    $instruction::Create($op::Ldarg_1),
    $instruction::Create($op::Callvirt,[dnlib.DotNet.IMethod]$roleGetter),
    $instruction::Create($op::Ldc_I4_3),
    $instruction::Create($op::Ceq),
    $instruction::Create($op::Ret),
    $valid,
    $instruction::Create($op::Ret)
)) { $validationPredicate.Body.Instructions.Add($item) }
# Media and Aux share the standard playback validator.
$factoryBody = $factory.Body.Instructions
$roleStored = $factoryBody | Where-Object { $_.OpCode.Code -eq 'Stloc_1' } | Select-Object -First 1
$gameValidator = $factoryBody | Where-Object { $_.OpCode.Code -eq 'Newobj' -and $_.Operand.ToString() -like '*GameValidator*' } | Select-Object -First 1
if (!$roleStored -or !$gameValidator) { throw 'Unexpected validator factory.' }
$gameBlock = $factoryBody[$factoryBody.IndexOf($gameValidator)-1]
$insertAt = $factoryBody.IndexOf($roleStored)+1
foreach ($role in $op::Ldc_I4_5,$op::Ldc_I4_6) {
    $factoryBody.Insert($insertAt++,$instruction::Create($op::Ldloc_1))
    $factoryBody.Insert($insertAt++,$instruction::Create($role))
    $factoryBody.Insert($insertAt++,$instruction::Create($op::Beq_S,$gameBlock))
}

$ctorBody = $constructor.Body.Instructions
$mapStore = $ctorBody | Where-Object { $_.OpCode.Code -eq 'Stsfld' -and $_.Operand.Name -eq '_defaultRoleByDeviceRole' } | Select-Object -First 1
$add = $ctorBody | Where-Object { $_.OpCode.Code -eq 'Callvirt' -and $_.Operand.Name -eq 'Add' } | Select-Object -First 1
if (!$mapStore -or !$add) { throw 'Unexpected default role map.' }
$index = $ctorBody.IndexOf($mapStore)
foreach ($role in $op::Ldc_I4_5,$op::Ldc_I4_6) {
    $ctorBody.Insert($index++,$instruction::Create($op::Dup))
    $ctorBody.Insert($index++,$instruction::Create($role))
    $ctorBody.Insert($index++,$instruction::Create($op::Ldc_I4_1))
    $ctorBody.Insert($index++,$instruction::Create($op::Callvirt,[dnlib.DotNet.IMethod]$add.Operand))
}

# Chat keeps its communications role. Set its multimedia role separately when selected.
$roleTask = @($service.NestedTypes | ForEach-Object Methods | Where-Object { $_.Name -like '<GetDefaultRoleChangeTasks>*' })
if ($roleTask.Count -ne 1) { throw 'Unexpected default role task.' }
$taskBody = $roleTask[0].Body.Instructions
if ($taskBody.Count -ne 12 -or $taskBody[10].Operand.Name -ne 'SetAudioDeviceAsDefault' -or $taskBody[4].Operand.Name -ne 'get_ID' -or $taskBody[8].Operand.Name -ne 'get_Role') {
    throw 'Unexpected default role task instructions.'
}
$taskReturn = $taskBody[11]
$extraInstructions = @(
    $instruction::Create($op::Call,[dnlib.DotNet.IMethod]$preferred),
    $instruction::Create($op::Ldc_I4_1),
    $instruction::Create($op::Bne_Un_S,$taskReturn),
    $instruction::Create($op::Ldarg_0),
    $instruction::Create($op::Ldfld,[dnlib.DotNet.IField]$taskBody[3].Operand),
    $instruction::Create($op::Callvirt,[dnlib.DotNet.IMethod]$roleGetter),
    $instruction::Create($op::Ldc_I4_1),
    $instruction::Create($op::Bne_Un_S,$taskReturn)
)
foreach ($existing in $taskBody[0..4]) {
    $extraInstructions += [dnlib.DotNet.Emit.Instruction]::new($existing.OpCode,$existing.Operand)
}
$extraInstructions += $instruction::Create($op::Ldc_I4_1)
$extraInstructions += $instruction::Create($op::Call,[dnlib.DotNet.IMethod]$taskBody[10].Operand)
$index = $taskBody.IndexOf($taskReturn)
foreach ($item in $extraInstructions) { $taskBody.Insert($index++,$item) }

# Check both multimedia and communications when Chat is selected.
$chatValidator = ($module.GetTypes() | Where-Object { $_.FullName -like '*.ChatRenderValidator' }).Methods | Where-Object Name -eq 'IsValid'
$chatBody = $chatValidator.Body.Instructions
$chatDefault = @($chatBody | Where-Object { $_.OpCode.Code -eq 'Callvirt' -and $_.Operand.Name -eq 'get_DefaultRole' })
if ($chatDefault.Count -ne 1 -or $chatBody[1].Operand.Name -ne '_device' -or $chatBody[$chatBody.Count-2].OpCode.Code -ne 'Ldc_I4_0') {
    throw 'Unexpected communications validator.'
}
$chatOriginal = $chatBody[0]
$chatInvalid = $chatBody[$chatBody.Count-2]
$index = 0
foreach ($item in @(
    $instruction::Create($op::Call,[dnlib.DotNet.IMethod]$preferred),
    $instruction::Create($op::Ldc_I4_1),
    $instruction::Create($op::Bne_Un_S,$chatOriginal),
    $instruction::Create($op::Ldarg_0),
    $instruction::Create($op::Ldfld,[dnlib.DotNet.IField]$chatBody[1].Operand),
    $instruction::Create($op::Callvirt,[dnlib.DotNet.IMethod]$chatDefault[0].Operand),
    $instruction::Create($op::Ldc_I4_1),
    $instruction::Create($op::And),
    $instruction::Create($op::Brfalse_S,$chatInvalid)
)) { $chatBody.Insert($index++,$item) }
# Route the relative volume shortcuts through one step, leaving the volume actions themselves intact.
$actions = $module.GetTypes() | Where-Object FullName -eq 'SoundStage.Services.EventActionHandlers.EventActionHandlerService'
$shortcuts = @($actions.Methods | Where-Object Name -eq 'KeyboardShortcutEventHandler')
if ($shortcuts.Count -ne 1 -or !$shortcuts[0].HasBody) { throw 'Unexpected keyboard shortcut handler.' }
$body = $shortcuts[0].Body
$expectedCalls = @{
    SetClassicMasterVolume = 2
    SetClassicVolume = 10
    AdjustStreamMasterVolume = 4
    AdjustStreamVolume = 20
}
$counts = @{}
$stepArguments = @(
    for ($index = 1; $index -lt $body.Instructions.Count; $index++) {
        $call = $body.Instructions[$index]
        if ($call.OpCode.Code -ne 'Callvirt' -or !$expectedCalls.ContainsKey([string]$call.Operand.Name)) { continue }
        $name = [string]$call.Operand.Name
        $argument = $body.Instructions[$index-1]
        if ($argument.OpCode.Code -ne 'Ldc_R4' -or [Math]::Abs([single]$argument.Operand) -ne [single]0.05) {
            throw "Unexpected shortcut step for $name."
        }
        $counts[$name]++
        $argument
    }
)
foreach ($name in $expectedCalls.Keys) {
    if ($counts[$name] -ne $expectedCalls[$name]) { throw "Unexpected shortcut count for $name." }
}

$intRef = [dnlib.DotNet.TypeRefUser]::new($module,'System','Int32',$fileType.ResolutionScope)
$intByRef = [dnlib.DotNet.ByRefSig]::new($module.CorLibTypes.Int32)
$tryParse = [dnlib.DotNet.MemberRefUser]::new($module,'TryParse',[dnlib.DotNet.MethodSig]::CreateStatic($module.CorLibTypes.Boolean,$module.CorLibTypes.String,$intByRef),$intRef)
$stepMethod = [dnlib.DotNet.MethodDefUser]::new('GetVolumeShortcutStep',[dnlib.DotNet.MethodSig]::CreateStatic($module.CorLibTypes.Single,$module.CorLibTypes.Single))
$stepMethod.Attributes = [dnlib.DotNet.MethodAttributes]'Private, Static, HideBySig'
$stepMethod.Body = [dnlib.DotNet.Emit.CilBody]::new()
$stepMethod.Body.InitLocals = $true
$points = [dnlib.DotNet.Emit.Local]::new($module.CorLibTypes.Int32)
$parsedPoints = [dnlib.DotNet.Emit.Local]::new($module.CorLibTypes.Int32)
[void]$stepMethod.Body.Variables.Add($points)
[void]$stepMethod.Body.Variables.Add($parsedPoints)
$stepPath = $instruction::Create($op::Ldstr,(Join-Path $SettingsDirectory 'volume-step.txt'))
$leaveTry = $instruction::Create($op::Nop)
$catchIO = $instruction::Create($op::Pop)
$catchAccess = $instruction::Create($op::Pop)
$calculate = $instruction::Create($op::Ldloc_0)
$positive = $instruction::Create($op::Ret)
foreach ($item in @(
    $instruction::Create($op::Ldc_I4_2),
    $instruction::Create($op::Stloc_0),
    $stepPath,
    $instruction::Create($op::Call,[dnlib.DotNet.IMethod]$readAllText),
    $instruction::Create($op::Ldloca_S,$parsedPoints),
    $instruction::Create($op::Call,[dnlib.DotNet.IMethod]$tryParse),
    $instruction::Create($op::Brfalse_S,$leaveTry),
    $instruction::Create($op::Ldloc_1),
    $instruction::Create($op::Ldc_I4_1),
    $instruction::Create($op::Blt_S,$leaveTry),
    $instruction::Create($op::Ldloc_1),
    $instruction::Create($op::Ldc_I4_S,[sbyte]20),
    $instruction::Create($op::Bgt_S,$leaveTry),
    $instruction::Create($op::Ldloc_1),
    $instruction::Create($op::Stloc_0),
    $leaveTry,
    $instruction::Create($op::Leave_S,$calculate),
    $catchIO,
    $instruction::Create($op::Leave_S,$calculate),
    $catchAccess,
    $instruction::Create($op::Leave_S,$calculate),
    $calculate,
    $instruction::Create($op::Conv_R4),
    $instruction::Create($op::Ldc_R4,[single]100),
    $instruction::Create($op::Div),
    $instruction::Create($op::Ldarg_0),
    $instruction::Create($op::Ldc_R4,[single]0),
    $instruction::Create($op::Bge_Un_S,$positive),
    $instruction::Create($op::Neg),
    $positive
)) { $stepMethod.Body.Instructions.Add($item) }
foreach ($handlerSpec in @(
    @{ Namespace='System.IO'; Name='IOException'; Start=$catchIO; End=$catchAccess },
    @{ Namespace='System'; Name='UnauthorizedAccessException'; Start=$catchAccess; End=$calculate }
)) {
    $handler = [dnlib.DotNet.Emit.ExceptionHandler]::new([dnlib.DotNet.Emit.ExceptionHandlerType]::Catch)
    $handler.TryStart = $stepPath
    $handler.TryEnd = $catchIO
    $handler.HandlerStart = $handlerSpec.Start
    $handler.HandlerEnd = $handlerSpec.End
    $handler.CatchType = [dnlib.DotNet.TypeRefUser]::new($module,$handlerSpec.Namespace,$handlerSpec.Name,$fileType.ResolutionScope)
    $stepMethod.Body.ExceptionHandlers.Add($handler)
}
$actions.Methods.Add($stepMethod)

# Insert the step lookup directly after the signed stock step at every keyboard shortcut call.
$body.SimplifyBranches()
foreach ($argument in $stepArguments) {
    $index = $body.Instructions.IndexOf($argument) + 1
    $body.Instructions.Insert($index,$instruction::Create($op::Call,[dnlib.DotNet.IMethod]$stepMethod))
}
$body.OptimizeBranches()
$module.Write($OutputDll)
