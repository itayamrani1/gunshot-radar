% =========================================================================
% SCAN 360 - סטפר זוויתי (COM3, ציר 2) + כרטיס MCC (רדאר FMCW 90-94 GHz)
% בכל מעלה: תזוזה -> עצירה -> התייצבות -> דגימה -> שמירה (1 שנייה לצעד)
% =========================================================================
clc; clear; close all;
try delete(serialportfind); catch, end

%% 1. פרמטרים
% --- סטפר ---
esp_port    = "COM7";
axis_n      = 2;          % ציר הסטפר בבקר
n_steps     = 36;        % מספר מדידות (לבדיקה מהירה: 10)
step_deg    = 1;          % גודל צעד [deg]
step_period = 1.0;        % זמן כולל לכל צעד [s]
settle_time = 0.1;        % התייצבות הקליע אחרי עצירה [s]
vel_deg_s   = 5;          % מהירות תנועה [deg/s]

% --- ADC ---
fs       = 50000;         % קצב דגימה [Hz]
rec_time = 0.5;           % זמן דגימה בכל זווית [s] (~16 צ'ירפים)

% --- רדאר FMCW (נשמר לקובץ לניתוח בהמשך) ---
radar.f_start = 90e9;
radar.f_stop  = 94e9;
radar.T_chirp = 0.03;

Ns = round(rec_time * fs);
ax = num2str(axis_n);

%% 2. חיבור לכרטיס MCC
try
    disp('>> מתחבר לכרטיס MCC...');
    d = daq("mcc");
    devs = daqlist("mcc");
    if isempty(devs)
        error('לא נמצא כרטיס MCC. וודא ש-InstaCal סגורה והכבל מחובר.');
    end
    myID = devs.DeviceID(1);
    disp(['   [V] זוהה כרטיס: ', devs.Model{1}]);
    addinput(d, myID, "Ai0", "Voltage");
    addinput(d, myID, "Ai1", "Voltage");
    addinput(d, myID, "Ai2", "Voltage");
    for i = 1:length(d.Channels)
        d.Channels(i).TerminalConfig = 'SingleEnded';
    end
    d.Rate = fs;
catch ME
    errordlg(['שגיאה בהתחברות לכרטיס: ' ME.message]);
    return;
end

%% 3. חיבור לבקר הסטפר
disp('>> מתחבר לבקר הסטפר...');
esp = connectESP(esp_port);
if isempty(esp)
    errordlg('אין תקשורת עם בקר הסטפר. בדוק: בקר דולק, כבל, מספר COM.');
    return;
end
esp.Timeout = 30;

for k = 1:10                                   % ניקוי שגיאות ישנות
    e = espQuery(esp, "TE?");
    if isempty(e) || startsWith(e, '0'), break; end
end
disp(['   [V] סטפר בציר ', ax, ': ', espQuery(esp, [ax 'ID?'])]);
writeline(esp, [ax 'MO']);  pause(0.5);        % הדלקת מנוע

vel_orig = str2double(espQuery(esp, [ax 'VA?']));
writeline(esp, sprintf('%sVA%f', ax, vel_deg_s));
fprintf('   מהירות: %.1f deg/s (מקורית: %.1f)\n', vel_deg_s, vel_orig);

%% 4. הקצאת זיכרון
data_all   = zeros(Ns, 3, n_steps, 'single');  % [דגימות x ערוצים x זוויות]
angle_meas = nan(n_steps, 1);                   % זווית בפועל מהבקר
step_time  = nan(n_steps, 1);
time       = (0:Ns-1)' / fs;

saveDir = 'Radar_Experiments_DB';
if ~exist(saveDir, 'dir'), mkdir(saveDir); end
tmpFile = fullfile(saveDir, '_autosave.mat');

%% 5. חלון עצירה
hStop = figure('Name', 'STOP', 'NumberTitle', 'off', 'MenuBar', 'none', ...
    'Units', 'normalized', 'Position', [0.4 0.4 0.2 0.2]);
setappdata(hStop, 'stop', false);
uicontrol(hStop, 'Style', 'pushbutton', 'String', 'STOP', ...
    'Units', 'normalized', 'Position', [0.1 0.1 0.8 0.8], ...
    'FontSize', 28, 'FontWeight', 'bold', 'BackgroundColor', [0.9 0.2 0.2], ...
    'ForegroundColor', 'w', 'Callback', @(~,~) setappdata(hStop, 'stop', true));

%% 6. סריקה
fss = 44100; tt = 0:1/fss:0.3; beep_snd = 0.5*sin(2*pi*1000*tt);
sound(beep_snd, fss); pause(0.5);

start_pos = str2double(espQuery(esp, [ax 'TP']));
fprintf('\n *** SCAN START: %d מדידות מזווית %.3f (~%.1f דקות) *** \n', ...
    n_steps, start_pos, n_steps*step_period/60);

k_done = 0;
try
    for k = 1:n_steps
        if ~ishandle(hStop) || getappdata(hStop, 'stop')
            disp('>> נעצר על ידי המשתמש.');
            break;
        end
        t0 = tic;

        % --- דגימה בזווית הנוכחית (המדידה הראשונה בזווית ההתחלה) ---
        angle_meas(k) = str2double(espQuery(esp, [ax 'TP']));
        tbl = read(d, seconds(rec_time));
        raw = tbl.Variables;
        n = min(Ns, size(raw, 1));
        data_all(1:n, 1:size(raw,2), k) = single(raw(1:n, :));
        k_done = k;

        % --- תזוזה למעלה הבאה ---
        if k < n_steps
            writeline(esp, sprintf('%sPR%f', ax, step_deg));
            writeline(esp, [ax 'WS']);                       % המתנה לעצירה
            espQuery(esp, [ax 'TP']);                        % מסנכרן עם סוף התנועה
            pause(settle_time);
        end

        % --- השלמה לשנייה ---
        el = toc(t0);
        if el < step_period, pause(step_period - el); end
        step_time(k) = toc(t0);

        fprintf('[%3d/%d] זווית %8.3f deg | זמן צעד %.2f s%s\n', k, n_steps, ...
            angle_meas(k), step_time(k), repmat(' <-- איטי!', 1, el > step_period));

        if mod(k, 30) == 0
            save(tmpFile, 'data_all', 'angle_meas', 'step_time', 'time', 'fs', 'radar', 'k', '-v7.3');
        end
        drawnow;                                              % מאפשר לחיצה על STOP
    end
    fprintf(' *** SCAN DONE *** \n');
catch ME
    disp('*** שגיאה במהלך הסריקה ***');
    disp(ME.message);
    save(tmpFile, 'data_all', 'angle_meas', 'step_time', 'time', 'fs', 'radar', 'k_done', '-v7.3');
    fprintf('   נשמרו %d מדידות ב: %s\n', k_done, tmpFile);
end
sound(beep_snd, fss);
if ishandle(hStop), close(hStop); end

%% 7. סגירת הסטפר
answer = questdlg('להחזיר את הסטפר לזווית ההתחלה?', 'Return', 'כן', 'לא', 'כן');
if strcmp(answer, 'כן')
    disp('>> חוזר לזווית ההתחלה...');
    writeline(esp, sprintf('%sPA%f', ax, start_pos));
    writeline(esp, [ax 'WS']);
    espQuery(esp, [ax 'TP']);
end
if ~isnan(vel_orig)
    writeline(esp, sprintf('%sVA%f', ax, vel_orig));
end
clear esp

if k_done == 0, return; end

%% 8. סיכום
data_all   = data_all(:, :, 1:k_done);
angle_meas = angle_meas(1:k_done);
step_time  = step_time(1:k_done);
fprintf('\n===== סיכום =====\n');
fprintf('מדידות: %d | זמן צעד ממוצע %.3f s | מקסימום %.3f s\n', ...
    k_done, mean(step_time), max(step_time));

%% 9. גרפים מהירים
ch_names = {'Radar 1','Radar 2','Radar 3'};
hFig = figure('Name', 'Scan 360 - raw data', 'Units', 'normalized', 'Position', [0.05 0.05 0.9 0.85]);
for q = 1:3
    subplot(3, 2, 2*q-1);
    imagesc(angle_meas, time*1e3, double(squeeze(data_all(:, q, :))));
    axis xy; colormap(gca, jet); colorbar;
    xlabel('Angle (deg)'); ylabel('Time (ms)');
    title([ch_names{q} ': voltage vs time vs angle']);
end

subplot(3, 2, 2);
idx = unique(round(linspace(1, k_done, 4)));
plot(time*1e3, double(squeeze(data_all(:, 1, idx)))); grid on;
xlim([0 4*radar.T_chirp*1e3]);
xlabel('Time (ms)'); ylabel('V'); title('Radar 1: examples (4 chirps)');
legend(compose('%.0f deg', angle_meas(idx)));

subplot(3, 2, 4);
plot(1:k_done, step_time, '.-'); grid on; yline(step_period, 'r--');
xlabel('Step #'); ylabel('Step time (s)'); title('Timing check');

subplot(3, 2, 6);
plot(1:k_done, angle_meas, '.-'); grid on;
xlabel('Step #'); ylabel('Angle (deg)'); title('Measured angle');

%% 10. שמירה
answer = questdlg('האם לשמור את תוצאות הסריקה?', 'Save Data', 'כן', 'לא', 'כן');
if strcmp(answer, 'כן')
    prompt = {'Experiment Name (English):', 'Notes:'};
    user_input = inputdlg(prompt, 'Save Details', [1 50; 1 50], {'Scan360', ''});
    if ~isempty(user_input)
        exp_name  = user_input{1};
        notes     = user_input{2};
        timestamp = char(datetime('now','Format','yyyyMMdd_HHmmss'));
        filename  = [timestamp '_' exp_name];
        save(fullfile(saveDir, [filename '.mat']), 'data_all', 'angle_meas', ...
            'step_time', 'time', 'fs', 'radar', 'notes', '-v7.3');
        saveas(hFig, fullfile(saveDir, [filename '.png']));
        msgbox(['נשמר בהצלחה בתיקייה: ' saveDir], 'Success');
    end
end

%% ===================== פונקציות עזר =====================
function esp = connectESP(port)
    esp = [];
    for b = [19200 921600]
        for f = ["hardware" "none"]
            try
                s = serialport(port, b, "FlowControl", f, "Timeout", 2);
                configureTerminator(s, "CR/LF", "CR");
                flush(s);
                v = espQuery(s, "VE?");
                if ~isempty(v)
                    fprintf('   [V] הבקר עונה (Baud=%d, Flow=%s): %s\n', b, f, v);
                    esp = s;
                    return;
                end
                clear s
            catch
            end
        end
    end
end

function out = espQuery(esp, cmd)
    writeline(esp, cmd);
    w = warning('off', 'all');
    r = readline(esp);
    warning(w);
    if isempty(r), out = ''; else, out = strtrim(char(r)); end
end