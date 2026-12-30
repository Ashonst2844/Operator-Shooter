{
    Compile and Run:
    fpc -Fu"C:\PascalLIB\SDL3-for-Pascal-main\units" main.pas -o"build\game.exe" && start "build\game.exe" or
    fpc -Fu"[PATH DIRECTORY]\SDL3-for-Pascal-main\units" main.pas -o"build\game.exe" && start "build\game.exe"

    CONTROL:
    WASD: Bergerak
    WASD + Shift: Sprint
    Klik Kiri: Tembak
    Klil Kanan: Ganti Peluru\Operator
}

program game;

{$mode objfpc}{$H+}

uses
    SysUtils, Math, SDL3;

const
    SCREEN_W = 1280;
    SCREEN_H = 720;
    MAX_BULLETS = 256;
    MAX_ENEMIES = 30;
    BULLET_SPEED = 780.0;
    MAX_ENEMY_SPEED = 420.0;
    MAX_LIVES = 5;

type
    TOpKind = (opAdd, opSub, opDiv, opMul, opMod);
    TAmmoKeyArray = array[TOpKind] of Boolean;
    TPlayer = record
        X, Y: Single;
        Speed: Single;
        Radius: Single;
        AimAngle: Single;
        FireCooldown: Single;
        FireInterval: Single;
        ActiveAmmo: TOpKind;
        Lives: Integer;
    end;
    TBullet = record
        Active: Boolean;
        Kind: TOpKind;
        X, Y, VX, VY: Single;
    end;
    TEnemy = record
        Active: Boolean;
        X, Y, Speed, Radius: Single;
        HP: Integer;
        FlashTimer: Single;
        OperandCount: Integer;
        Operands: array[0..2] of Integer;
        Ops: array[0..1] of TOpKind;
        MissingOpIdx: Integer;
        TargetResult: Integer;
    end;
    TScreen = (ScreenMain, ScreenPause, ScreenGame);
    TAction = (Next, Previous);

var
    Window: PSDL_Window = nil;
    Renderer: PSDL_Renderer = nil;

    Event: TSDL_Event;
    Running: Boolean = True;
    LastTicks, NowTicks: UInt64;
    Dt: Single;

    Player: TPlayer;
    PrevRKey: Boolean = False;
    Bullets: array[0..MAX_BULLETS - 1] of TBullet;
    Enemies: array[0..MAX_ENEMIES - 1] of TEnemy;
    SpawnTimer: Single = 2.0;
    Score: Integer = 0;
    Screen: TScreen;

function ApplyOp(A, B: Integer; Op: TOpKind; out Value: Integer): Boolean;
begin
    Result := False;
    Value := 0;
    case Op of
        opAdd: begin Value := A + B; Result := True; end;
        opSub: begin Value := A - B; Result := True; end;
        opMul: begin Value := A * B; Result := True; end;
        opDiv: begin
            if (B = 0) or ((A mod B) <> 0) then Exit;
            Value := A div B; Result := True;
        end;
        opMod: begin
            if B = 0 then Exit;
            Value := A mod B; Result := True;
        end;
    end;
end;

function EvalExpression(OperandCount: Integer; const Operands: array of Integer; const Ops: array of TOpKind; out ResultVal: Integer): Boolean;
var
    Vals: array[0..2] of Integer;
    CurOps: array[0..1] of TOpKind;
    OpCount, I, J, Tmp: Integer;
begin
    Result := False;
    ResultVal := 0;
    if (OperandCount < 2) or (OperandCount > 3) then Exit;

    OpCount := OperandCount - 1;
    for I := 0 to OperandCount - 1 do Vals[I] := Operands[I];
    for I := 0 to OpCount - 1 do CurOps[I] := Ops[I];

    I := 0;
    while I < OpCount do begin
        if CurOps[I] in [opMul, opDiv, opMod] then begin
            if not ApplyOp(Vals[I], Vals[I + 1], CurOps[I], Tmp) then Exit;
            Vals[I] := Tmp;
            for J := I + 1 to OpCount - 2 do Vals[J] := Vals[J + 1];
            for J := I to OpCount - 2 do CurOps[J] := CurOps[J + 1];
            Dec(OpCount);
        end else Inc(I);
    end;

    ResultVal := Vals[0];
    for I := 0 to OpCount - 1 do begin
        if not ApplyOp(ResultVal, Vals[I + 1], CurOps[I], Tmp) then Exit;
        ResultVal := Tmp;
    end;
    Result := True;
end;

function OpChar(Op: TOpKind): Char;
begin
    case Op of
        opAdd: Result := '+';
        opSub: Result := '-';
        opDiv: Result := '/';
        opMul: Result := '*';
        opMod: Result := '%';
    else
        Result := '?';
    end;
end;

function FormatEnemyEquation(const E: TEnemy): string;
var
    I: Integer;
    S: string;
begin
    S := IntToStr(E.Operands[0]);
    for I := 0 to E.OperandCount - 2 do begin
        if I = E.MissingOpIdx then S := S + '...'
        else S := S + OpChar(E.Ops[I]);
        S := S + IntToStr(E.Operands[I + 1]);
    end;
    Result := S + '=' + IntToStr(E.TargetResult);
end;

procedure RenderScaledDebugText(Renderer: PSDL_Renderer; X, Y, Scale: Single; const Text: AnsiString; R, G, B: Byte);
begin
    SDL_SetRenderScale(Renderer, Scale, Scale);
    SDL_SetRenderDrawColor(Renderer, R, G, B, 255);
    SDL_RenderDebugText(Renderer, X / Scale, Y / Scale, PAnsiChar(Text));
    SDL_SetRenderScale(Renderer, 1.0, 1.0);
end;

procedure GenerateMathProblem(var E: TEnemy);
const MAX_TRIES = 120;
var
    TryCount, I, MatchCount, CandidateVal: Integer;
    TestOps: array[0..1] of TOpKind;
    CandidateOp: TOpKind;
begin
    for TryCount := 1 to MAX_TRIES do begin
        E.OperandCount := 2;

        for I := 0 to E.OperandCount - 1 do E.Operands[I] := 1 + Random(9);
        E.Ops[0] := TOpKind(Random(Ord(High(TOpKind)) + 1));

        E.MissingOpIdx := 0;

        if not EvalExpression(E.OperandCount, E.Operands, E.Ops, E.TargetResult) then Continue;
        if (E.TargetResult < -20) or (E.TargetResult > 99) then Continue;

        MatchCount := 0;
        TestOps[0] := E.Ops[0];
        for CandidateOp := Low(TOpKind) to High(TOpKind) do begin
            TestOps[0] := CandidateOp;
            if EvalExpression(E.OperandCount, E.Operands, TestOps, CandidateVal) then
                if CandidateVal = E.TargetResult then Inc(MatchCount);
        end;

        if MatchCount = 1 then Exit;
    end;

    E.OperandCount := 2;
    E.Operands[0] := 1; E.Operands[1] := 2;
    E.Ops[0] := opAdd;
    E.MissingOpIdx := 0;
    E.TargetResult := 3;
end;

procedure InitGame;
var I: Integer;
begin
    Player.X := SCREEN_W * 0.5;
    Player.Y := SCREEN_H * 0.5;
    Player.Speed := 260.0;
    Player.Radius := 18.0;
    Player.AimAngle := 0.0;
    Player.FireCooldown := 0.0;
    Player.FireInterval := 0.16;
    Player.ActiveAmmo := opAdd;
    Player.Lives := MAX_LIVES;

    Score := 0;
    SpawnTimer := 1.2;
    PrevRKey := False;

    for I := 0 to MAX_BULLETS - 1 do Bullets[I].Active := False;
    for I := 0 to MAX_ENEMIES - 1 do Enemies[I].Active := False;
end;

procedure SpawnBullet(X, Y, Angle: Single; Kind: TOpKind);
var I: Integer;
begin
    for I := 0 to MAX_BULLETS - 1 do if not Bullets[I].Active then begin
        Bullets[I].Active := True;
        Bullets[I].Kind := Kind;
        Bullets[I].X := X;
        Bullets[I].Y := Y;
        Bullets[I].VX := Cos(Angle) * BULLET_SPEED;
        Bullets[I].VY := Sin(Angle) * BULLET_SPEED;
        Exit;
    end;
end;

procedure SpawnEnemy;
var I, Edge: Integer;
begin
    for I := 0 to MAX_ENEMIES - 1 do if not Enemies[I].Active then begin
        Edge := Random(4);
        case Edge of
            0: begin Enemies[I].X := Random(SCREEN_W); Enemies[I].Y := -30; end;
            1: begin Enemies[I].X := SCREEN_W + 30; Enemies[I].Y := Random(SCREEN_H); end;
            2: begin Enemies[I].X := Random(SCREEN_W); Enemies[I].Y := SCREEN_H + 30; end;
            else begin Enemies[I].X := -30; Enemies[I].Y := Random(SCREEN_H); end;
        end;

        Enemies[I].Active := True;
        Enemies[I].Speed := 75.0 + Random(35);
        Enemies[I].Radius := 48.0;
        Enemies[I].HP := 1;
        Enemies[I].FlashTimer := 0.0;
        GenerateMathProblem(Enemies[I]);
        Exit;
    end;
end;

procedure CycleAmmo(var ActiveOp: TOpKind; Action: TAction);
begin
    if Action = Next then begin
        if ActiveOp = High(TOpKind) then ActiveOp := Low(TOpKind)
        else ActiveOp := Succ(ActiveOp);
    end else begin
        if ActiveOp = Low(TOpKind) then ActiveOp := High(TOpKind)
        else ActiveOp := Pred(ActiveOp);
    end;
end;

procedure UpdateCombat(Delta: Single);
var
    I, J: Integer;
    Ang, Dist, HitDist: Single;
    CorrectOp: TOpKind;
begin
    SpawnTimer := SpawnTimer - Delta;
    if SpawnTimer <= 0.0 then begin
        SpawnEnemy;
        SpawnTimer := Max(0.9, 2.4 - Score * 0.02);
    end;

    for I := 0 to MAX_BULLETS - 1 do if Bullets[I].Active then begin
        Bullets[I].X := Bullets[I].X + Bullets[I].VX * Delta;
        Bullets[I].Y := Bullets[I].Y + Bullets[I].VY * Delta;
        if (Bullets[I].X < -32) or (Bullets[I].X > SCREEN_W + 32) or (Bullets[I].Y < -32) or (Bullets[I].Y > SCREEN_H + 32) then Bullets[I].Active := False;
    end;

    for I := 0 to MAX_ENEMIES - 1 do if Enemies[I].Active then begin
        if Enemies[I].FlashTimer > 0.0 then Enemies[I].FlashTimer := Enemies[I].FlashTimer - Delta;

        Ang := ArcTan2(Player.Y - Enemies[I].Y, Player.X - Enemies[I].X);
        Enemies[I].X := Enemies[I].X + Cos(Ang) * Enemies[I].Speed * Delta;
        Enemies[I].Y := Enemies[I].Y + Sin(Ang) * Enemies[I].Speed * Delta;

        Dist := Hypot(Player.X - Enemies[I].X, Player.Y - Enemies[I].Y);
        if Dist < (Player.Radius + Enemies[I].Radius) then begin
            Enemies[I].Active := False;
            if Player.Lives > 0 then Dec(Player.Lives);
            Continue;
        end;

        for J := 0 to MAX_BULLETS - 1 do if Bullets[J].Active then begin
            HitDist := Enemies[I].Radius + 5.0;
            if Hypot(Bullets[J].X - Enemies[I].X, Bullets[J].Y - Enemies[I].Y) <= HitDist then begin
                Bullets[J].Active := False;
                CorrectOp := Enemies[I].Ops[Enemies[I].MissingOpIdx];

                if Bullets[J].Kind = CorrectOp then begin
                    Dec(Enemies[I].HP);
                    if Enemies[I].HP <= 0 then begin
                        Enemies[I].Active := False;
                        Inc(Score);
                    end;
                end else begin
                    Enemies[I].Speed := Min(MAX_ENEMY_SPEED, Enemies[I].Speed * 1.35);
                    Enemies[I].FlashTimer := 0.22;
                end;
                Break;
            end;
        end;
    end;
end;

procedure UpdatePlayer(var P: TPlayer; Delta: Single);
var
    Keys: PBoolean;
    MoveX, MoveY, Len, MouseX, MouseY: Single;
    Buttons: UInt32;
    CurrSpeed: Single;
begin
    if P.FireCooldown > 0.0 then P.FireCooldown := P.FireCooldown - Delta;

    CurrSpeed:=P.Speed;

    Keys := SDL_GetKeyboardState(nil);
    if Keys <> nil then begin
        MoveX := 0.0; MoveY := 0.0;
        if Keys[SDL_SCANCODE_W] then MoveY := MoveY - 1.0;
        if Keys[SDL_SCANCODE_S] then MoveY := MoveY + 1.0;
        if Keys[SDL_SCANCODE_A] then MoveX := MoveX - 1.0;
        if Keys[SDL_SCANCODE_D] then MoveX := MoveX + 1.0;
        
        if (Keys[SDL_SCANCODE_LSHIFT]) and ((MoveX <> 0) or (MoveY <> 0)) then CurrSpeed:=CurrSpeed*2.0 else CurrSpeed:=P.Speed;
        Len := Hypot(MoveX, MoveY);
        if Len > 0.0 then begin
            MoveX := MoveX / Len;
            MoveY := MoveY / Len;
        end;

        P.X := EnsureRange(P.X + MoveX * CurrSpeed * Delta, P.Radius, SCREEN_W - P.Radius);
        P.Y := EnsureRange(P.Y + MoveY * CurrSpeed * Delta, P.Radius, SCREEN_H - P.Radius);
    end;

    Buttons := SDL_GetMouseState(@MouseX, @MouseY);
    P.AimAngle := ArcTan2(MouseY - P.Y, MouseX - P.X);

    if ((Buttons and SDL_BUTTON_LMASK) <> 0) and (P.FireCooldown <= 0.0) then begin
        SpawnBullet(P.X + Cos(P.AimAngle) * (P.Radius + 8.0), P.Y + Sin(P.AimAngle) * (P.Radius + 8.0), P.AimAngle, P.ActiveAmmo);
        P.FireCooldown := P.FireInterval;
    end;
end;

procedure SetAmmoColor(Renderer: PSDL_Renderer; Op: TOpKind; Active: Boolean);
var Alpha: Byte;
begin
    if Active then Alpha := 255 else Alpha := 110;
    case Op of
        opAdd: SDL_SetRenderDrawColor(Renderer, 80, 220, 140, Alpha);
        opSub: SDL_SetRenderDrawColor(Renderer, 255, 190, 70, Alpha);
        opDiv: SDL_SetRenderDrawColor(Renderer, 90, 190, 255, Alpha);
        opMul: SDL_SetRenderDrawColor(Renderer, 255, 105, 105, Alpha);
        opMod: SDL_SetRenderDrawColor(Renderer, 195, 130, 255, Alpha);
    end;
end;

procedure ManuScreen;
var Rect: TSDL_FRect;
begin
    Rect.x := 0; Rect.y := 0;
    Rect.w := SCREEN_W; Rect.h := SCREEN_H;
    SDL_SetRenderDrawColor(Renderer, 10, 12, 18, 200);
    SDL_RenderFillRect(Renderer, @Rect);

    RenderScaledDebugText(Renderer, SCREEN_W * 0.5 - 125.0, SCREEN_H * 0.5 - 32.0, 2.5, 'Operator - Shooter', 255, 95, 95);
    RenderScaledDebugText(Renderer, SCREEN_W * 0.5 - 100.0, SCREEN_H * 0.5 + 24.0, 1.4, 'TEKAN [ENTER] UNTUK MULAI', 255, 255, 255);
    RenderScaledDebugText(Renderer, SCREEN_W * 0.5 - 100.0, SCREEN_H * 0.5 + 50.0, 1.4, 'Control:', 230, 230, 230);
    RenderScaledDebugText(Renderer, SCREEN_W * 0.5 - 100.0, SCREEN_H * 0.5 + 65.0, 1.4, 'WASD: Move', 230, 230, 230);
    RenderScaledDebugText(Renderer, SCREEN_W * 0.5 - 100.0, SCREEN_H * 0.5 + 80.0, 1.4, 'Shift: Sprint', 230, 230, 230);
    RenderScaledDebugText(Renderer, SCREEN_W * 0.5 - 100.0, SCREEN_H * 0.5 + 95.0, 1.4, 'L Click: Shoot', 230, 230, 230);
    RenderScaledDebugText(Renderer, SCREEN_W * 0.5 - 100.0, SCREEN_H * 0.5 + 110.0, 1.4, 'R Click: Switch Bullet (Next)', 230, 230, 230);
    RenderScaledDebugText(Renderer, SCREEN_W * 0.5 - 100.0, SCREEN_H * 0.5 + 125.0, 1.4, 'CTRL + R Click: Switch Bullet (Previous)', 230, 230, 230);
end;

procedure RenderGame;
var
    I, Idx: Integer;
    Rect, Border: TSDL_FRect;
    Op: TOpKind;
    EqText, HudText: AnsiString;
    SlotLabels: array[TOpKind] of AnsiString = ('+', '-', '/', '*', '%');
begin
    SDL_SetRenderDrawColor(Renderer, 24, 28, 36, 255);
    SDL_RenderClear(Renderer);

    if Screen = ScreenMain then begin
        ManuScreen;
        SDL_RenderPresent(Renderer);
        Exit;
    end;

    for I := 0 to MAX_ENEMIES - 1 do if Enemies[I].Active then begin
        Rect.x := Enemies[I].X - Enemies[I].Radius;
        Rect.y := Enemies[I].Y - Enemies[I].Radius;
        Rect.w := Enemies[I].Radius * 1.7;
        Rect.h := Enemies[I].Radius * 1.7;

        if Enemies[I].FlashTimer > 0.0 then SDL_SetRenderDrawColor(Renderer, 255, 65, 65, 255)
        else SDL_SetRenderDrawColor(Renderer, 54, 62, 78, 255);
        SDL_RenderFillRect(Renderer, @Rect);

        EqText := FormatEnemyEquation(Enemies[I]);
        RenderScaledDebugText(Renderer, Enemies[I].X - (Length(EqText) * 6.4), Enemies[I].Y - 6.4, 1.6, EqText, 255, 255, 255);
    end;

    for I := 0 to MAX_BULLETS - 1 do if Bullets[I].Active then begin
        SetAmmoColor(Renderer, Bullets[I].Kind, True);
        Rect.x := Bullets[I].X - 3.5;
        Rect.y := Bullets[I].Y - 3.5;
        Rect.w := 7.0;
        Rect.h := 7.0;
        SDL_RenderFillRect(Renderer, @Rect);
    end;

    Rect.x := Player.X - Player.Radius;
    Rect.y := Player.Y - Player.Radius;
    Rect.w := Player.Radius * 2.0;
    Rect.h := Player.Radius * 2.0;
    SDL_SetRenderDrawColor(Renderer, 72, 196, 255, 255);
    SDL_RenderFillRect(Renderer, @Rect);

    SDL_SetRenderDrawColor(Renderer, 255, 224, 92, 255);
    SDL_RenderLine(Renderer, Player.X, Player.Y, Player.X + Cos(Player.AimAngle) * 38.0, Player.Y + Sin(Player.AimAngle) * 38.0);

    Idx := 0;
    for Op := Low(TOpKind) to High(TOpKind) do begin
        Rect.x := 20.0 + Idx * 62.0;
        Rect.y := 20.0;
        Rect.w := 54.0;
        Rect.h := 36.0;

        if Op = Player.ActiveAmmo then begin
            Border.x := Rect.x - 3.0; Border.y := Rect.y - 3.0;
            Border.w := Rect.w + 6.0; Border.h := Rect.h + 6.0;
            SDL_SetRenderDrawColor(Renderer, 255, 255, 255, 255);
            SDL_RenderFillRect(Renderer, @Border);
        end;

        SetAmmoColor(Renderer, Op, Op = Player.ActiveAmmo);
        SDL_RenderFillRect(Renderer, @Rect);
        RenderScaledDebugText(Renderer, Rect.x + (Rect.w * 0.5), (Rect.h + Rect.y) * 0.5, 2.0, SlotLabels[Op], 255, 255, 255);
        Inc(Idx);
    end;

    HudText := Format('SCORE: %d   LIVES: %d', [Score, Player.Lives]);
    RenderScaledDebugText(Renderer, 20.0, 88.0, 1.2, HudText, 255, 255, 255);

    for I := 0 to MAX_LIVES - 1 do begin
        Rect.x := 20.0 + I * 26.0;
        Rect.y := 68.0;
        Rect.w := 20.0;
        Rect.h := 12.0;
        if I < Player.Lives then SDL_SetRenderDrawColor(Renderer, 240, 75, 95, 255)
        else SDL_SetRenderDrawColor(Renderer, 60, 66, 78, 255);
        SDL_RenderFillRect(Renderer, @Rect);
    end;

    if Player.Lives <= 0 then begin
        Rect.x := 0; Rect.y := 0;
        Rect.w := SCREEN_W; Rect.h := SCREEN_H;
        SDL_SetRenderDrawColor(Renderer, 10, 12, 18, 200);
        SDL_RenderFillRect(Renderer, @Rect);

        RenderScaledDebugText(Renderer, SCREEN_W * 0.5 - 88.0, SCREEN_H * 0.5 - 32.0, 2.5, 'GAME OVER', 255, 95, 95);
        HudText := Format('FINAL SCORE: %d - TEKAN [R] UNTUK COBA LAGI', [Score]);
        RenderScaledDebugText(Renderer, SCREEN_W * 0.5 - 205.0, SCREEN_H * 0.5 + 16.0, 1.4, HudText, 255, 255, 255);
    end;

    SDL_RenderPresent(Renderer);
end;

var
    Keys: PBoolean;
    RDown, EnterDown: Boolean;
    PrevEnterKey: Boolean = False;
begin
    Randomize;
    if not SDL_Init(SDL_INIT_VIDEO) then Halt(1);
    Window := SDL_CreateWindow('Math Shooter - SDL3 Pascal', SCREEN_W, SCREEN_H, 0);
    if Window = nil then begin SDL_Quit; Halt(1); end;
    Renderer := SDL_CreateRenderer(Window, nil);
    if Renderer = nil then begin SDL_DestroyWindow(Window); SDL_Quit; Halt(1); end;

    InitGame;
    Screen := ScreenMain;
    LastTicks := SDL_GetTicks;

    while Running do begin
        while SDL_PollEvent(@Event) do begin
            if Event.common.type_ = SDL_EVENT_QUIT then Running := False
            else if (Event.common.type_ = SDL_EVENT_MOUSE_BUTTON_DOWN) and
                    (Event.button.button = SDL_BUTTON_RIGHT) then begin
                Keys := SDL_GetKeyboardState(nil);
                if (Keys <> nil) and
                        (Keys[SDL_SCANCODE_LCTRL] or Keys[SDL_SCANCODE_RCTRL]) then
                    CycleAmmo(Player.ActiveAmmo, Previous)
                else
                    CycleAmmo(Player.ActiveAmmo, Next);
            end;
        end;

        NowTicks := SDL_GetTicks;
        Dt := Min(0.05, (NowTicks - LastTicks) / 1000.0);
        LastTicks := NowTicks;

        Keys := SDL_GetKeyboardState(nil);
        if Screen = ScreenMain then begin
            EnterDown := (Keys <> nil) and Keys[SDL_SCANCODE_RETURN];
            if EnterDown and (not PrevEnterKey) then Screen := ScreenGame;
            PrevEnterKey := EnterDown;
        end else if Player.Lives > 0 then begin
            PrevRKey := False;
            UpdatePlayer(Player, Dt);
            UpdateCombat(Dt);
        end else begin
            RDown := (Keys <> nil) and Keys[SDL_SCANCODE_R];
            if RDown and (not PrevRKey) then InitGame;
            PrevRKey := RDown;
        end;

        RenderGame;
    end;

    SDL_DestroyRenderer(Renderer);
    SDL_DestroyWindow(Window);
    SDL_Quit;
end.